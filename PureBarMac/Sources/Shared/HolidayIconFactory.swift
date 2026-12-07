//
//  HolidayIconFactory.swift
//  PureBarMac
//
//  Created by Claude on 12/17/25.
//

import AppKit

/**
 Factory for creating holiday icons in different styles.
 */
@MainActor
enum HolidayIconFactory {
  private enum Constants {
    static let iconSize: Double = 9
    static let textBadgeSize: Double = 11
  }

  private struct TodayIconKey: Hashable {
    let pointSize: Double
    let weight: NSFont.Weight
  }

  private static var holidayIconCache = [HolidayIconStyle: NSImage]()
  private static var workdayIconCache = [HolidayIconStyle: NSImage]()
  private static var menuPreviewCache = [HolidayIconStyle: NSImage]()
  private static var todayIconCache = [TodayIconKey: NSImage]()

  /// Get holiday (day off) icon based on style
  static func holidayIcon(style: HolidayIconStyle) -> NSImage {
    if let cached = holidayIconCache[style] {
      return cached
    }

    let icon: NSImage = switch style {
    case .default:
      .with(symbolName: "circle.fill", pointSize: Constants.iconSize)
    case .symbol:
      .with(symbolName: "moon.fill", pointSize: Constants.iconSize)
    case .textBadge:
      createTextBadge(text: "休", backgroundColor: .systemGreen)
    }

    holidayIconCache[style] = icon
    return icon
  }

  /// Get workday (work on holiday) icon based on style
  static func workdayIcon(style: HolidayIconStyle) -> NSImage {
    if let cached = workdayIconCache[style] {
      return cached
    }

    let icon: NSImage = switch style {
    case .default:
      .with(symbolName: "briefcase.fill", pointSize: Constants.iconSize)
    case .symbol:
      .with(symbolName: "briefcase.circle.fill", pointSize: Constants.iconSize)
    case .textBadge:
      createTextBadge(text: "班", backgroundColor: .systemRed)
    }

    workdayIconCache[style] = icon
    return icon
  }

  /// Get "今" icon for the "go to today" button in textBadge mode
  static func todayIcon(pointSize: Double, weight: NSFont.Weight = .semibold) -> NSImage {
    let key = TodayIconKey(pointSize: pointSize, weight: weight)
    if let cached = todayIconCache[key] {
      return cached
    }

    let font = NSFont.systemFont(ofSize: pointSize, weight: weight)
    let image = NSImage.with(text: "今", font: font).asTemplate
    todayIconCache[key] = image
    return image
  }

  /// Menu preview icon showing holiday + workday icons side by side
  static func menuPreviewIcon(style: HolidayIconStyle) -> NSImage {
    if let cached = menuPreviewCache[style] {
      return cached
    }

    let holiday: NSImage
    let workday: NSImage

    switch style {
    case .default:
      holiday = .with(symbolName: "circle.fill", pointSize: Constants.iconSize, paletteColor: .systemGreen)
      workday = .with(symbolName: "briefcase.fill", pointSize: Constants.iconSize, paletteColor: .systemRed)
    case .symbol:
      holiday = .with(symbolName: "moon.fill", pointSize: Constants.iconSize, paletteColor: .systemGreen)
      workday = .with(symbolName: "briefcase.circle.fill", pointSize: Constants.iconSize, paletteColor: .systemRed)
    case .textBadge:
      holiday = holidayIcon(style: .textBadge)
      workday = workdayIcon(style: .textBadge)
    }

    let spacing: Double = 3
    let totalWidth = holiday.size.width + spacing + workday.size.width
    let height = max(holiday.size.height, workday.size.height)
    let size = CGSize(width: totalWidth, height: height)

    let image = NSImage(size: size, flipped: false) { _ in
      let holidayY = (height - holiday.size.height) / 2
      holiday.draw(
        in: CGRect(origin: CGPoint(x: 0, y: holidayY), size: holiday.size),
        from: .zero,
        operation: .sourceOver,
        fraction: 1
      )

      let workdayX = holiday.size.width + spacing
      let workdayY = (height - workday.size.height) / 2
      workday.draw(
        in: CGRect(origin: CGPoint(x: workdayX, y: workdayY), size: workday.size),
        from: .zero,
        operation: .sourceOver,
        fraction: 1
      )

      return true
    }

    menuPreviewCache[style] = image
    return image
  }

  /// Create a text badge icon (circle + text)
  private static func createTextBadge(text: String, backgroundColor: NSColor) -> NSImage {
    let size = CGSize(width: Constants.textBadgeSize, height: Constants.textBadgeSize)
    return NSImage(size: size, flipped: false) { rect in
      backgroundColor.setFill()
      NSBezierPath(ovalIn: rect).fill()

      let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.boldSystemFont(ofSize: 7),
        .foregroundColor: NSColor.white,
      ]

      let textSize = text.size(withAttributes: attributes)
      let textRect = CGRect(
        x: (rect.width - textSize.width) / 2,
        y: (rect.height - textSize.height) / 2 - 0.5, // Fine-tune vertical centering
        width: textSize.width,
        height: textSize.height
      )

      text.draw(in: textRect, withAttributes: attributes)
      return true
    }
  }
}
