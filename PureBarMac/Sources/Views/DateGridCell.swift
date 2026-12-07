//
//  DateGridCell.swift
//  PureBarMac
//
//  Created by cyan on 12/22/23.
//

import AppKit
import AppKitControls
import EventKit
import PureBarKit

/**
 Grid cell that draws a day, including its solar date and lunar date and decorating views.

 Example: 22 初十
 */
final class DateGridCell: NSCollectionViewItem {
  static let reuseIdentifier = NSUserInterfaceItemIdentifier("DateGridCell")

  private enum LunarLayout {
    case lunar
    case solarOnly
  }

  private(set) var cellDate: Date?
  var renderGeneration: UInt64 = 0
  private var displayedMonthDate: Date?
  private var cellEvents = [EKCalendarItem]()
  private var isDateSelected = false
  private var isHovered = false
  private var appliedLunarLayout: LunarLayout?

  // Callback when the cell is clicked to select the date
  var onDateSelected: ((Date, [EKCalendarItem]) -> Void)?

  private let containerView: CustomButton = {
    let button = CustomButton()
    button.setAccessibilityElement(true)
    button.setAccessibilityRole(.button)
    button.setAccessibilityHelp(Localized.UI.accessibilitySelectDate)

    return button
  }()

  private let highlightView: NSView = {
    let view = NSView()
    view.wantsLayer = true
    view.alphaValue = 0
    view.setAccessibilityHidden(true)

    view.layer?.cornerRadius = AppDesign.cellCornerRadius
    view.layer?.cornerCurve = .continuous

    return view
  }()

  private let selectionContainerView: NSView = {
    let view = NSView()
    view.wantsLayer = true
    view.isHidden = true
    view.setAccessibilityHidden(true)

    view.layer?.cornerCurve = .continuous
    view.layer?.masksToBounds = true

    return view
  }()

  private let solarLabel: TextLabel = {
    let label = TextLabel()
    label.textColor = Colors.primaryLabel
    label.font = .mediumSystemFont(ofSize: Constants.solarFontSize)
    label.setAccessibilityHidden(true)

    return label
  }()

  private let lunarLabel: TextLabel = {
    let label = TextLabel()
    label.textColor = Colors.primaryLabel
    label.font = .mediumSystemFont(ofSize: Constants.lunarFontSize)
    label.setAccessibilityHidden(true)

    return label
  }()

  private let eventView: EventView = {
    let view = EventView()
    view.setAccessibilityHidden(true)

    return view
  }()

  /// The solar date and, when shown, the lunar date. Centered in the selection circle while the event dots
  /// hang below the circle, so days with and without events look the same.
  private let dateContentView = NSView()

  private let selectionRingView: NSView = {
    let view = NSView()
    view.wantsLayer = true
    view.setAccessibilityHidden(true)

    view.layer?.borderWidth = Constants.selectionBorderWidth
    view.layer?.cornerRadius = AppDesign.cellCornerRadius
    view.layer?.cornerCurve = .continuous

    return view
  }()

  // Glass effect views for macOS 26+ (stored as Any to avoid availability issues)
  private var glassSelectionView: Any?

  private let holidayView: NSImageView = {
    let view = NSImageView()
    view.isHidden = true
    view.setAccessibilityHidden(true)

    return view
  }()

  private var holidayViewWidthConstraint: NSLayoutConstraint?
  private var holidayViewHeightConstraint: NSLayoutConstraint?
  private var dateContentCenterYConstraint: NSLayoutConstraint?
  private var dateContentBottomLunarConstraint: NSLayoutConstraint?
  private var dateContentBottomSolarConstraint: NSLayoutConstraint?
  private var indicatorSizeConstraints = [NSLayoutConstraint]()

  /// Diameter of the hover / selection circle, depends on whether the lunar line is shown.
  private var indicatorSize = Constants.stateIndicatorSize
}

// MARK: - Life Cycle

extension DateGridCell {
  override func loadView() {
    // Required prior to macOS Sonoma
    view = NSView(frame: .zero)
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    setUp()
  }

  override func viewDidLayout() {
    super.viewDidLayout()
    containerView.frame = view.bounds

    let isDarkMode = view.effectiveAppearance.isDarkMode
    let reduceTransparency = AppPreferences.Accessibility.reduceTransparency
    let accentColor = Colors.controlAccent.resolvedColor(with: view.effectiveAppearance)

    // All interaction surfaces share the same circle geometry.
    let radius = indicatorSize / 2

    let hoverAlpha: Double
    if reduceTransparency {
      hoverAlpha = isDarkMode ? 0.10 : 0.07
    } else {
      hoverAlpha = isDarkMode ? 0.05 : 0.03
    }
    let hoverColor = (isDarkMode ? NSColor.white : NSColor.black)
      .withAlphaComponent(hoverAlpha)
    highlightView.layer?.backgroundColor = hoverColor.cgColor
    highlightView.layer?.cornerRadius = radius

    let fillAlpha: Double
    if reduceTransparency {
      fillAlpha = isDarkMode ? 0.22 : 0.18
    } else {
      fillAlpha = isDarkMode ? 0.15 : 0.11
    }
    let borderAlpha = isDarkMode ? 0.45 : 0.34
    let usesGlass = AppDesign.modernStyle && !reduceTransparency

    selectionContainerView.layer?.cornerRadius = radius
    selectionRingView.layer?.cornerRadius = radius
    selectionRingView.layer?.borderWidth = Constants.selectionBorderWidth
    selectionRingView.layer?.borderColor = accentColor
      .withAlphaComponent(borderAlpha)
      .cgColor
    selectionRingView.layer?.backgroundColor = accentColor
      .withAlphaComponent(usesGlass ? 0.04 : fillAlpha)
      .cgColor

    // Tahoe gets a tinted glass surface; Reduce Transparency uses the solid fallback above.
    if #available(macOS 26.0, *), AppDesign.modernStyle {
      let glassSelectionView = glassSelectionView as? NSGlassEffectView
      glassSelectionView?.isHidden = reduceTransparency
      glassSelectionView?.cornerRadius = radius
      glassSelectionView?.tintColor = accentColor.withAlphaComponent(isDarkMode ? 0.14 : 0.10)
    }
  }
}

// MARK: - Updating

extension DateGridCell {
  func updateViews(
    cellDate: Date,
    cellEvents: [EKCalendarItem],
    monthDate: Date?
  ) {
    self.cellDate = cellDate
    self.displayedMonthDate = monthDate
    self.cellEvents = cellEvents

    let currentDate = Date.now
    let solarComponents = Calendar.solar.dateComponents([.year, .month, .day], from: cellDate)
    let showLunar = AppPreferences.Calendar.showLunarDates
    applyLunarLayout(showLunar: showLunar)

    let solarMonthDay = solarComponents.fourDigitsMonthDay

    let holidayType = HolidayManager.default.typeOf(
      year: solarComponents.year ?? 0, // It's too broken to have year as nil
      monthDay: solarMonthDay
    )

    // Solar day label
    if let day = solarComponents.day {
      solarLabel.stringValue = String(day)
    } else {
      Logger.assertFail("Failed to get solar day from date: \(cellDate)")
    }

    if showLunar {
      let lunarInfo = solarComponents.year.flatMap { LunarCalendar.default.info(of: $0) }
      updateLunarLabel(cellDate: cellDate, solarMonthDay: solarMonthDay, lunarInfo: lunarInfo)
    } else {
      lunarLabel.stringValue = ""
    }

    // Reload event dot views
    eventView.updateEvents(cellEvents)

    // Holiday indicator icons
    let iconStyle = AppPreferences.Calendar.holidayIconStyle
    let iconSize: Double = iconStyle == .textBadge ? Constants.textBadgeIconSize : Constants.defaultIconSize
    holidayViewWidthConstraint?.constant = iconSize
    holidayViewHeightConstraint?.constant = iconSize

    switch holidayType {
    case .none:
      holidayView.isHidden = true
      holidayView.image = nil
      holidayView.contentTintColor = nil
    case .workday:
      holidayView.isHidden = false
      holidayView.image = HolidayIconFactory.workdayIcon(style: iconStyle)
      // textBadge style already includes color, no need for additional tinting
      holidayView.contentTintColor = iconStyle == .textBadge ? nil : .systemRed
    case .holiday:
      holidayView.isHidden = false
      holidayView.image = HolidayIconFactory.holidayIcon(style: iconStyle)
      holidayView.contentTintColor = iconStyle == .textBadge ? nil : .systemGreen
    }

    updateOpacity(monthDate: monthDate)

    let mainInfo: String = {
      var components: [String] = []
      // E.g. [Holiday]
      if let holidayLabel = AppLocalizer.holidayLabel(of: holidayType) {
        components.append(holidayLabel)
      }

      // Formatted lunar date, e.g., 癸卯年冬月十五 (leading numbers are removed to be concise)
      if showLunar {
        let lunarDate = Constants.lunarDateFormatter.string(from: cellDate)
        components.append(lunarDate.removingLeadingDigits)
      }

      // Date ruler, e.g., "(10 days ago)"
      if let daysBetween = Calendar.solar.daysBetween(from: currentDate, to: cellDate) {
        if daysBetween == 0 {
          components.append(Localized.Calendar.todayLabel)
        } else {
          let format = daysBetween > 0 ? Localized.Calendar.daysLaterFormat : Localized.Calendar.daysAgoFormat
          components.append(String.localizedStringWithFormat(format, abs(daysBetween)))
        }
      }

      return components.joined()
    }()

    let accessibleDetails = {
      let eventTitles = cellEvents.compactMap { $0.title }

      // Only the main info
      if eventTitles.isEmpty {
        return mainInfo
      }

      // Full version, each trailing line is an event title
      return [mainInfo, eventTitles.joined(separator: "\n")].joined(separator: "\n\n")
    }()

    // Combine all visually available information to get the accessibility label
    containerView.setAccessibilityLabel([
      solarLabel.stringValue,
      showLunar ? lunarLabel.stringValue : nil,
      accessibleDetails,
    ].compactMap { $0 }.joined(separator: " "))
  }

  func reloadDisplay(monthDate: Date?) {
    guard let cellDate else {
      return
    }

    updateViews(
      cellDate: cellDate,
      cellEvents: cellEvents,
      monthDate: monthDate
    )
  }

  func updateOpacity(monthDate: Date?) {
    displayedMonthDate = monthDate

    let currentDate = Date.now
    let cellDate = cellDate ?? currentDate

    let solarComponents = Calendar.solar.dateComponents([.month], from: cellDate)
    let isDateToday = Calendar.solar.isDate(cellDate, inSameDayAs: currentDate)
    let usesAccent = isDateToday || isDateSelected

    // Today is marked by accent text; selection adds the surrounding accent surface.
    solarLabel.font = .systemFont(
      ofSize: Constants.solarFontSize,
      weight: usesAccent ? .semibold : .medium
    )

    if let monthDate, Calendar.solar.month(from: monthDate) == solarComponents.month {
      // Current month: use primary color
      solarLabel.textColor = usesAccent ? Colors.controlAccent : Colors.primaryLabel
      lunarLabel.textColor = Colors.primaryLabel

      if Calendar.solar.isDateInWeekend(cellDate) && !isDateToday && !isDateSelected {
        // Current month weekend: 70% alpha (medium strength)
        solarLabel.alphaValue = AlphaLevels.secondary
      } else {
        // Current month weekday: 100% alpha (strongest)
        solarLabel.alphaValue = AlphaLevels.primary
      }

      // Intentional, secondary alpha is used only for labels at weekends
      eventView.alphaValue = AlphaLevels.primary
    } else {
      // Non-current month: use secondary color with reduced alpha (weakest)
      solarLabel.textColor = usesAccent ? Colors.controlAccent : Colors.secondaryLabel
      lunarLabel.textColor = Colors.secondaryLabel
      // An actively selected overflow date remains legible while its event metadata stays subdued.
      solarLabel.alphaValue = isDateSelected ? AlphaLevels.primary : 0.6

      // Event dots and holiday indicator use lower opacity
      eventView.alphaValue = 0.5
    }

    lunarLabel.alphaValue = solarLabel.alphaValue
    holidayView.alphaValue = eventView.alphaValue
  }

  func cancelHighlight() {
    isHovered = false
    updateHover(animated: false)
  }

  func setSelected(_ selected: Bool) {
    let wasSelected = isDateSelected
    isDateSelected = selected

    if wasSelected != selected {
      animateSelection(show: selected)
    } else {
      setSelectionVisible(selected)
    }

    updateHover(animated: wasSelected != selected)

    if cellDate != nil {
      updateOpacity(monthDate: displayedMonthDate)
    }
  }
}

// MARK: - Private

private extension DateGridCell {
  enum Constants {
    static let solarFontSize: Double = FontSizes.regular
    static let lunarFontSize: Double = FontSizes.small
    static let eventViewHeight: Double = 10
    static let selectionBorderWidth: Double = 1
    static let defaultIconSize: Double = 9
    static let textBadgeIconSize: Double = 11
    static let lunarDateFormatter: DateFormatter = .lunarDate
    /// Encloses the solar and lunar dates when the lunar line is shown, the dots hang below the circle.
    static let stateIndicatorSize: Double = 34
    /// Encloses just the solar date when the lunar line is hidden, the dots hang below the circle.
    static let solarOnlyIndicatorSize: Double = 26
    /// Digits leave more room above their ink than the lunar line leaves below,
    /// the two lines are nudged up by this much to look centered in the circle.
    static let lunarOpticalOffset: Double = 1
  }

  enum AnimationConstants {
    static let selectionShowDuration: TimeInterval = 0.14
    static let selectionHideDuration: TimeInterval = 0.10
    static let selectionInitialScale: Double = 0.96
    static let hoverDuration: TimeInterval = 0.08
  }

  func setUp() {
    view.addSubview(containerView)
    containerView.addAction { [weak self] in
      self?.handleCellClick()
    }
    containerView.onMouseHover = { [weak self] isHovered in
      self?.setHovered(isHovered)
    }

    highlightView.translatesAutoresizingMaskIntoConstraints = false
    containerView.addSubview(highlightView)

    selectionContainerView.translatesAutoresizingMaskIntoConstraints = false
    containerView.addSubview(selectionContainerView)

    selectionRingView.translatesAutoresizingMaskIntoConstraints = false
    selectionContainerView.addSubview(selectionRingView)

    dateContentView.translatesAutoresizingMaskIntoConstraints = false
    containerView.addSubview(dateContentView)

    solarLabel.translatesAutoresizingMaskIntoConstraints = false
    dateContentView.addSubview(solarLabel)

    lunarLabel.translatesAutoresizingMaskIntoConstraints = false
    dateContentView.addSubview(lunarLabel)

    eventView.translatesAutoresizingMaskIntoConstraints = false
    containerView.addSubview(eventView)

    // The circle encloses the date lines and the dots hang below the circle,
    // the circle is shifted up by half the dots row so both stay centered as a group.
    let indicatorCenterYOffset = -Constants.eventViewHeight / 2
    let dateContentCenterY = dateContentView.centerYAnchor.constraint(equalTo: selectionContainerView.centerYAnchor)
    dateContentCenterYConstraint = dateContentCenterY
    dateContentBottomLunarConstraint = dateContentView.bottomAnchor.constraint(equalTo: lunarLabel.bottomAnchor)
    dateContentBottomSolarConstraint = dateContentView.bottomAnchor.constraint(equalTo: solarLabel.bottomAnchor)

    indicatorSizeConstraints = [
      highlightView.widthAnchor.constraint(equalToConstant: indicatorSize),
      highlightView.heightAnchor.constraint(equalToConstant: indicatorSize),
      selectionContainerView.widthAnchor.constraint(equalToConstant: indicatorSize),
      selectionContainerView.heightAnchor.constraint(equalToConstant: indicatorSize),
    ]

    NSLayoutConstraint.activate(indicatorSizeConstraints + [
      highlightView.centerXAnchor.constraint(equalTo: containerView.centerXAnchor),
      highlightView.centerYAnchor.constraint(equalTo: containerView.centerYAnchor, constant: indicatorCenterYOffset),
      selectionContainerView.centerXAnchor.constraint(equalTo: containerView.centerXAnchor),
      selectionContainerView.centerYAnchor.constraint(equalTo: containerView.centerYAnchor, constant: indicatorCenterYOffset),

      selectionRingView.leadingAnchor.constraint(equalTo: selectionContainerView.leadingAnchor),
      selectionRingView.topAnchor.constraint(equalTo: selectionContainerView.topAnchor),
      selectionRingView.trailingAnchor.constraint(equalTo: selectionContainerView.trailingAnchor),
      selectionRingView.bottomAnchor.constraint(equalTo: selectionContainerView.bottomAnchor),

      dateContentView.centerXAnchor.constraint(equalTo: containerView.centerXAnchor),
      dateContentCenterY,

      solarLabel.centerXAnchor.constraint(equalTo: dateContentView.centerXAnchor),
      solarLabel.topAnchor.constraint(equalTo: dateContentView.topAnchor),

      lunarLabel.centerXAnchor.constraint(equalTo: dateContentView.centerXAnchor),
      lunarLabel.topAnchor.constraint(equalTo: solarLabel.bottomAnchor),

      eventView.centerXAnchor.constraint(equalTo: containerView.centerXAnchor),
      eventView.topAnchor.constraint(equalTo: selectionContainerView.bottomAnchor),
      eventView.heightAnchor.constraint(equalToConstant: Constants.eventViewHeight),
    ])

    holidayView.translatesAutoresizingMaskIntoConstraints = false
    containerView.addSubview(holidayView)

    let widthConstraint = holidayView.widthAnchor.constraint(equalToConstant: 9)
    let heightConstraint = holidayView.heightAnchor.constraint(equalToConstant: 9)
    holidayViewWidthConstraint = widthConstraint
    holidayViewHeightConstraint = heightConstraint

    NSLayoutConstraint.activate([
      holidayView.topAnchor.constraint(equalTo: containerView.topAnchor, constant: -3.5),
      holidayView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor, constant: -1.5),
      widthConstraint,
      heightConstraint,
    ])

    applyLunarLayout(showLunar: AppPreferences.Calendar.showLunarDates)

    let longPressRecognizer = NSPressGestureRecognizer(target: self, action: #selector(onLongPress(_:)))
    longPressRecognizer.minimumPressDuration = 0.5
    view.addGestureRecognizer(longPressRecognizer)

    // Setup the selected glass surface for macOS 26+.
    if #available(macOS 26.0, *), AppDesign.modernStyle {
      setupGlassEffects()
    }
  }

  @available(macOS 26.0, *)
  func setupGlassEffects() {
    let isDarkMode = view.effectiveAppearance.isDarkMode
    let glassSelection = NSGlassEffectView()
    glassSelection.cornerRadius = indicatorSize / 2
    glassSelection.tintColor = Colors.controlAccent
      .resolvedColor(with: view.effectiveAppearance)
      .withAlphaComponent(isDarkMode ? 0.14 : 0.10)
    glassSelection.translatesAutoresizingMaskIntoConstraints = false
    glassSelection.setAccessibilityHidden(true)

    selectionContainerView.addSubview(glassSelection, positioned: .below, relativeTo: selectionRingView)
    NSLayoutConstraint.activate([
      glassSelection.leadingAnchor.constraint(equalTo: selectionContainerView.leadingAnchor),
      glassSelection.topAnchor.constraint(equalTo: selectionContainerView.topAnchor),
      glassSelection.trailingAnchor.constraint(equalTo: selectionContainerView.trailingAnchor),
      glassSelection.bottomAnchor.constraint(equalTo: selectionContainerView.bottomAnchor),
    ])
    self.glassSelectionView = glassSelection
  }

  func updateLunarLabel(cellDate: Date, solarMonthDay: String, lunarInfo: LunarInfo?) {
    let lunarComponents = Calendar.lunar.dateComponents([.year, .month, .day], from: cellDate)
    let lastDayOfLunarYear = Calendar.lunar.lastDayOfYear(from: cellDate)
    let isLeapLunarMonth = Calendar.lunar.isLeapMonth(from: cellDate)
    let lunarMonthDay = lunarComponents.fourDigitsMonthDay

    if let day = lunarComponents.day {
      if day == 1, let month = lunarComponents.month {
        // The Chinese character "月" will shift the layout slightly to the left,
        // add a "thin space" to make it optically centered.
        lunarLabel.stringValue = "\u{2009}" + AppLocalizer.chineseMonth(of: month - 1, isLeap: isLeapLunarMonth)
      } else {
        lunarLabel.stringValue = AppLocalizer.chineseDay(of: day - 1)
      }
    } else {
      Logger.assertFail("Failed to get lunar day from date: \(cellDate)")
    }

    // Prefer solar term over normal lunar day
    if let solarTerm = lunarInfo?.solarTerms[solarMonthDay] {
      lunarLabel.stringValue = AppLocalizer.solarTerm(of: solarTerm)
    }

    // Prefer lunar holiday over solar term
    if let lunarHoliday = AppLocalizer.lunarFestival(of: lunarMonthDay) {
      lunarLabel.stringValue = lunarHoliday
    }

    // Chinese New Year's Eve, the last day of the lunar year, not necessarily a certain date
    if let lastDayOfLunarYear, Calendar.lunar.isDate(cellDate, inSameDayAs: lastDayOfLunarYear) {
      lunarLabel.stringValue = Localized.Calendar.chineseNewYearsEve
    }
  }

  func applyLunarLayout(showLunar: Bool) {
    let targetLayout: LunarLayout = showLunar ? .lunar : .solarOnly
    guard appliedLunarLayout != targetLayout else {
      return
    }

    appliedLunarLayout = targetLayout
    lunarLabel.isHidden = !showLunar
    indicatorSize = showLunar ? Constants.stateIndicatorSize : Constants.solarOnlyIndicatorSize

    // The date lines end at the lunar line only when it is shown,
    // deactivate first so the two constraints never overlap within one layout pass
    let (inactiveBottom, activeBottom) = showLunar
      ? (dateContentBottomSolarConstraint, dateContentBottomLunarConstraint)
      : (dateContentBottomLunarConstraint, dateContentBottomSolarConstraint)
    inactiveBottom?.isActive = false
    activeBottom?.isActive = true

    dateContentCenterYConstraint?.constant = showLunar ? -Constants.lunarOpticalOffset : 0
    indicatorSizeConstraints.forEach { $0.constant = indicatorSize }

    // Corner radii follow the circle size in viewDidLayout
    view.needsLayout = true
  }

  func handleCellClick() {
    guard let cellDate else {
      return Logger.assertFail("Missing cellDate to continue")
    }

    // Haptic feedback for glass-like tactile experience
    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)

    // Notify parent view to update event list immediately (no animation delay)
    onDateSelected?(cellDate, cellEvents)
  }

  @objc func onLongPress(_ recognizer: NSPressGestureRecognizer) {
    guard recognizer.state == .began, let cellDate else {
      return
    }

    NSHapticFeedbackManager.defaultPerformer.perform(
      .generic,
      performanceTime: .now
    )

    (NSApp.delegate as? AppDelegate)?.countDaysBetween(targetDate: cellDate)
  }
}

// MARK: - Interaction State

private extension DateGridCell {
  func setHovered(_ hovered: Bool) {
    guard isHovered != hovered else {
      return
    }

    isHovered = hovered
    updateHover(animated: true)
  }

  func updateHover(animated: Bool) {
    let targetAlpha = isHovered && !isDateSelected ? 1.0 : 0.0

    guard animated, !AppPreferences.Accessibility.reduceMotion else {
      highlightView.layer?.removeAllAnimations()
      highlightView.alphaValue = targetAlpha
      return
    }

    NSAnimationContext.runAnimationGroup { context in
      context.duration = AnimationConstants.hoverDuration
      context.timingFunction = CAMediaTimingFunction(name: .easeOut)
      highlightView.animator().alphaValue = targetAlpha
    }
  }

  func animateSelection(show: Bool) {
    guard !AppPreferences.Accessibility.reduceMotion else {
      setSelectionVisible(show)
      return
    }

    selectionContainerView.layer?.removeAllAnimations()

    if show {
      selectionContainerView.isHidden = false
      selectionContainerView.alphaValue = 0

      if let layer = selectionContainerView.layer {
        let scaleAnimation = CABasicAnimation(keyPath: "transform")
        scaleAnimation.fromValue = NSValue(caTransform3D: centeredScaleTransform(
          of: layer,
          scale: AnimationConstants.selectionInitialScale
        ))
        scaleAnimation.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        scaleAnimation.duration = AnimationConstants.selectionShowDuration
        scaleAnimation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(scaleAnimation, forKey: "selectionScale")
      }

      NSAnimationContext.runAnimationGroup { context in
        context.duration = AnimationConstants.selectionShowDuration
        context.timingFunction = CAMediaTimingFunction(name: .easeOut)
        selectionContainerView.animator().alphaValue = 1
      }
    } else {
      NSAnimationContext.runAnimationGroup { context in
        context.duration = AnimationConstants.selectionHideDuration
        context.timingFunction = CAMediaTimingFunction(name: .easeOut)
        selectionContainerView.animator().alphaValue = 0
      } completionHandler: { [weak self] in
        Task { @MainActor [weak self] in
          guard let self, !self.isDateSelected else {
            return
          }

          self.selectionContainerView.isHidden = true
        }
      }
    }
  }

  func setSelectionVisible(_ visible: Bool) {
    selectionContainerView.layer?.removeAllAnimations()
    selectionContainerView.alphaValue = visible ? 1 : 0
    selectionContainerView.isHidden = !visible
  }

  /**
   A scale transform around the center of the layer.

   AppKit anchors the layer of a view at its corner, a plain "transform.scale" makes the circle
   grow toward one side, which reads as the circle sliding down when a date is selected.
   */
  func centeredScaleTransform(of layer: CALayer, scale: Double) -> CATransform3D {
    let offsetX = layer.bounds.width * (0.5 - layer.anchorPoint.x)
    let offsetY = layer.bounds.height * (0.5 - layer.anchorPoint.y)
    let toCenter = CATransform3DMakeTranslation(-offsetX, -offsetY, 0)
    let scaled = CATransform3DConcat(toCenter, CATransform3DMakeScale(scale, scale, 1))
    return CATransform3DConcat(scaled, CATransform3DMakeTranslation(offsetX, offsetY, 0))
  }
}
