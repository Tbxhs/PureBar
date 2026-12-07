//
//  DateGridView.swift
//  PureBarMac
//
//  Created by cyan on 12/21/23.
//

import AppKit
import EventKit
import PureBarKit

/**
 Grid view to show dates of a month.
 */
final class DateGridView: NSView {
  private var monthDate: Date?
  private var dataSource: NSCollectionViewDiffableDataSource<Section, Model>?
  private var selectedDate: Date?
  private var renderGeneration: UInt64 = 0
  private nonisolated(unsafe) var loadEventsTask: Task<Void, Never>?

  // Callback when a date is selected (date, events, animated)
  var onDateSelected: ((Date, [EKCalendarItem], Bool) -> Void)?

  private let collectionView: NSCollectionView = {
    let view = NSCollectionView()
    view.setAccessibilityElement(true)
    view.setAccessibilityRole(.group)
    view.setAccessibilityLabel(Localized.UI.accessibilityDateGridArea)
    view.setAccessibilityHelp(Localized.UI.accessibilityEnterToSelectDates)
    view.backgroundColors = [.clear]

    return view
  }()

  deinit {
    loadEventsTask?.cancel()
  }

  init() {
    super.init(frame: .zero)

    dataSource = NSCollectionViewDiffableDataSource<Section, Model>(collectionView: collectionView) { [weak self] (collectionView: NSCollectionView, indexPath: IndexPath, object: Model) -> NSCollectionViewItem? in
      let cell = collectionView.makeItem(withIdentifier: DateGridCell.reuseIdentifier, for: indexPath)
      if let cell = cell as? DateGridCell {
        cell.renderGeneration = self?.renderGeneration ?? 0
        cell.updateViews(
          cellDate: object.date,
          cellEvents: object.events,
          monthDate: self?.monthDate
        )

        // Set selection callback
        cell.onDateSelected = { [weak self] date, events in
          self?.handleDateSelection(date: date, events: events)
        }

        // Update selection state
        if let self, let selectedDate = self.selectedDate {
          let isSelected = Calendar.solar.isDate(object.date, inSameDayAs: selectedDate)
          cell.setSelected(isSelected)
        } else {
          cell.setSelected(false)
        }
      } else {
        Logger.assertFail("Invalid cell type is found: \(cell)")
      }

      return cell
    }

    collectionView.collectionViewLayout = createLayout()
    collectionView.register(DateGridCell.self, forItemWithIdentifier: DateGridCell.reuseIdentifier)
    collectionView.delegate = self
    addSubview(collectionView)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func layout() {
    super.layout()
    collectionView.frame = bounds
  }

  func cancelHighlight() {
    visibleCells.forEach { $0.cancelHighlight() }
  }

  func clearSelection() {
    selectedDate = nil
    visibleCells.forEach { $0.setSelected(false) }
  }

  private func handleDateSelection(date: Date, events: [EKCalendarItem]) {
    // Don't do anything if the same date is clicked again
    if let selectedDate, Calendar.solar.isDate(date, inSameDayAs: selectedDate) {
      return
    }

    // Update selection
    selectedDate = date

    // Update all cells
    visibleCells.forEach { cell in
      if let cellDate = cell.cellDate {
        cell.setSelected(Calendar.solar.isDate(cellDate, inSameDayAs: date))
      } else {
        cell.setSelected(false)
      }
    }

    // Notify parent view
    onDateSelected?(date, events, true)
  }
}

// MARK: - NSCollectionViewDelegate

extension DateGridView: NSCollectionViewDelegate {
  func collectionView(
    _ collectionView: NSCollectionView,
    shouldSelectItemsAt indexPaths: Set<IndexPath>
  ) -> Set<IndexPath> {
    // This is to disable the selection, which can be triggered by VoiceOver
    Set()
  }
}

// MARK: - Updating

extension DateGridView {
  func updateCalendar(
    date monthDate: Date,
    selectedDate: Date? = nil,
    animatedSelection: Bool = true
  ) {
    guard let allDates = Calendar.solar.allDatesFillingMonth(from: monthDate) else {
      return Logger.assertFail("Failed to generate the calendar")
    }

    guard let startDate = allDates.first, let endDate = allDates.last else {
      return Logger.assertFail("Missing any dates from: \(monthDate)")
    }

    loadEventsTask?.cancel()
    self.monthDate = monthDate
    self.selectedDate = selectedDate

    let cachedEvents = CalendarManager.default.caches(from: startDate, to: endDate)
    reloadData(allDates: allDates, events: cachedEvents)
    syncSelectionState()

    if let selectedDate {
      notifySelectedDateEvents(selectedDate, animated: animatedSelection)
    }

    loadEventsTask = Task { [weak self] in
      let items = await CalendarManager.default.fetchItems(from: startDate, to: endDate)
      guard !Task.isCancelled, let self, self.monthDate == monthDate else {
        return
      }

      if cachedEvents == nil || !Self.areSameEvents(cachedEvents, items) {
        self.reloadData(
          allDates: allDates,
          events: items,
          diffable: false,
          reconfigures: cachedEvents != nil
        )

        if let currentSelection = self.selectedDate {
          self.notifySelectedDateEvents(currentSelection, animated: true)
        }
      }

      // Preload adjacent months to match 6-row view without over-fetching
      let preloadDates = [
        Calendar.solar.date(byAdding: .month, value: -1, to: monthDate),
        Calendar.solar.date(byAdding: .month, value: 1, to: monthDate),
      ].compactMap { $0 }

      for preloadDate in preloadDates {
        guard !Task.isCancelled else {
          return
        }

        await CalendarManager.default.preload(date: preloadDate)
      }
    }
  }

  /**
   Refetch events of the displayed month in place, keeping the month and the selected date.
   */
  func reloadEvents() {
    guard let monthDate, let allDates = Calendar.solar.allDatesFillingMonth(from: monthDate) else {
      return
    }

    guard let startDate = allDates.first, let endDate = allDates.last else {
      return Logger.assertFail("Missing any dates from: \(monthDate)")
    }

    let cachedEvents = CalendarManager.default.caches(from: startDate, to: endDate)
    if let cachedEvents {
      reloadData(allDates: allDates, events: cachedEvents, diffable: false, reconfigures: true)
      if let currentSelection = selectedDate {
        notifySelectedDateEvents(currentSelection, animated: true)
      }
    }

    loadEventsTask?.cancel()
    loadEventsTask = Task { [weak self] in
      let items = await CalendarManager.default.fetchItems(from: startDate, to: endDate)
      guard !Task.isCancelled, let self, self.monthDate == monthDate else {
        return
      }

      if cachedEvents == nil || !Self.areSameEvents(cachedEvents, items) {
        self.reloadData(
          allDates: allDates,
          events: items,
          diffable: false,
          reconfigures: true
        )

        if let currentSelection = self.selectedDate {
          self.notifySelectedDateEvents(currentSelection, animated: true)
        }
      }
    }
  }
}

// MARK: - Private

private extension DateGridView {
  enum Section {
    case `default`
  }

  var visibleCells: [DateGridCell] {
    collectionView.visibleItems().compactMap {
      $0 as? DateGridCell
    }
  }

  /**
   Returns a 7 (column) * 6 (rows) grid layout for the collection.
   */
  func createLayout() -> NSCollectionViewLayout {
    let spacing = CGFloat(AppDesign.dateCellSpacing)
    let item = NSCollectionLayoutItem(
      layoutSize: NSCollectionLayoutSize(
        widthDimension: .fractionalWidth(1 / Double(Calendar.solar.numberOfDaysInWeek)),
        heightDimension: .fractionalHeight(1)
      )
    )
    item.contentInsets = NSDirectionalEdgeInsets(
      top: spacing * 0.5,
      leading: spacing * 0.5 + 1,
      bottom: spacing * 0.5,
      trailing: spacing * 0.5 + 1
    )

    let group = NSCollectionLayoutGroup.horizontal(
      layoutSize: NSCollectionLayoutSize(
        widthDimension: .fractionalWidth(1),
        heightDimension: .fractionalHeight(1 / Double(Calendar.solar.numberOfRowsInMonth))
      ),
      subitems: [item]
    )

    let section = NSCollectionLayoutSection(group: group)
    section.interGroupSpacing = 0
    section.contentInsets = NSDirectionalEdgeInsets(
      top: 0,
      leading: 0,
      bottom: 1,  // Adjusted to match left/right margins (2.5pt total with item bottom inset)
      trailing: 0
    )
    let layout = NSCollectionViewCompositionalLayout(section: section)
    return layout
  }

  @MainActor
  func reloadData(allDates: [Date], events: [EKCalendarItem]?, diffable: Bool = true, reconfigures: Bool = false) {
    cancelHighlight()
    Logger.log(.debug, "Reloading dateGridView: \(allDates.count) items")

    var snapshot = NSDiffableDataSourceSnapshot<Section, Model>()
    snapshot.appendSections([Section.default])

    snapshot.appendItems(allDates.map { date in
      let dayEvents = events?.filter {
        $0.overlaps(
          startOfDay: Calendar.solar.startOfDay(for: date),
          endOfDay: Calendar.solar.endOfDay(for: date)
        )
      } ?? []
      return Model(
        date: date,
        events: AppPreferences.Calendar.pastEventsStyle.displayed(dayEvents).oldestToNewest
      )
    })

    // Refetched events can equal the previous ones while holding newer data, configure every cell again
    if reconfigures {
      snapshot.reloadItems(snapshot.itemIdentifiers)
    }

    renderGeneration &+= 1
    let currentGeneration = renderGeneration

    // Disable the animation when cache is not hit, to avoid subsequent updates being ignored
    let animated = diffable && events != nil && !AppPreferences.Accessibility.reduceMotion
    dataSource?.apply(snapshot, animatingDifferences: animated)

    // Cells kept by an animated diff are not configured again by the cell provider,
    // force update only on those cells for properties outside the diffable model
    // (displayed month, lunar display preference, holiday style).
    visibleCells.forEach {
      if $0.renderGeneration != currentGeneration {
        $0.renderGeneration = currentGeneration
        $0.reloadDisplay(monthDate: monthDate)
      }
    }
  }

  func syncSelectionState() {
    visibleCells.forEach { cell in
      if let cellDate = cell.cellDate, let selectedDate {
        cell.setSelected(Calendar.solar.isDate(cellDate, inSameDayAs: selectedDate))
      } else {
        cell.setSelected(false)
      }
    }
  }

  func notifySelectedDateEvents(_ date: Date, animated: Bool) {
    let events = dataSource?.snapshot().itemIdentifiers.first {
      Calendar.solar.isDate($0.date, inSameDayAs: date)
    }?.events ?? []
    onDateSelected?(date, events, animated)
  }

  static func areSameEvents(_ lhs: [EKCalendarItem]?, _ rhs: [EKCalendarItem]) -> Bool {
    guard let lhs, lhs.count == rhs.count else {
      return false
    }

    return zip(lhs, rhs).allSatisfy { left, right in
      left.calendarItemIdentifier == right.calendarItemIdentifier
        && left.title == right.title
        && left.startOfItem == right.startOfItem
        && left.endOfItem == right.endOfItem
        && left.isAllDayItem == right.isAllDayItem
        && left.isPendingItem == right.isPendingItem
        && left.calendar?.calendarIdentifier == right.calendar?.calendarIdentifier
    }
  }
}

private struct Model: Hashable {
  let date: Date
  let events: [EKCalendarItem]

  func hash(into hasher: inout Hasher) {
    hasher.combine(date)
    hasher.combine(events)
  }

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.date == rhs.date && lhs.events == rhs.events
  }
}
