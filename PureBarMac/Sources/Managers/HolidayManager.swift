//
//  HolidayManager.swift
//  PureBarMac
//
//  Created by cyan on 12/24/23.
//

import AppKit
import PureBarKit

enum HolidayType: Int {
  case workday = 1
  case holiday = 2
}

/**
 For public holidays.
 */
@MainActor
final class HolidayManager {
  static let `default` = HolidayManager()
  nonisolated static let defaultEndpoint = Constants.endpoint

  private var defaultData = [FileType]()
  private var cachedData = [FileType]()

  private init() {
    if let defaultDirectory, let data = contentsOf(directory: defaultDirectory) {
      defaultData = data
    } else {
      Logger.assertFail("Failed to load default holidays")
    }

    ensureDirectory(cachesDirectory)
    reloadCachedFiles()
  }

  var defaultsEnabled = AppPreferences.Calendar.defaultHolidays

  func reloadCachedFiles() {
    if let data = contentsOf(directory: cachesDirectory) {
      cachedData = data
    } else {
      // Empty or non-existent directory is valid, especially on first launch
      cachedData = []
      Logger.log(.info, "No cached holidays found")
    }
  }

  func typeOf(year: Int, monthDay: String) -> HolidayType? {
    guard defaultsEnabled else {
      return nil
    }

    let yearKey = String(year)

    // Prefer cached data (may include newer years) over default data
    for data in cachedData {
      if let value = data[yearKey]?[monthDay], let type = HolidayType(rawValue: value) {
        return type
      }
    }

    for data in defaultData {
      if let value = data[yearKey]?[monthDay], let type = HolidayType(rawValue: value) {
        return type
      }
    }

    return nil
  }

  @discardableResult
  nonisolated func fetchDefaultHolidays(from urlString: String = Constants.endpoint) async -> Bool {
    guard let url = URL(string: urlString) else {
      Logger.assertFail("Failed to create the URL: \(urlString)")
      return false
    }

    guard let (data, response) = try? await URLSession.shared.data(from: url) else {
      Logger.log(.error, "Failed to reach out to the server")
      return false
    }

    guard let status = (response as? HTTPURLResponse)?.statusCode, status == 200 else {
      Logger.log(.error, "Failed to get the update")
      return false
    }

    guard let contents = try? JSONSerialization.jsonObject(with: data), contents is FileType else {
      Logger.log(.error, "Invalid online data is found")
      return false
    }

    Logger.log(.info, "Successfully fetched default holidays")

    do {
      try await data.write(
        to: cachesDirectory.appending(
          path: url.lastPathComponent,
          directoryHint: .notDirectory
        ),
        options: .atomic
      )

      await reloadCachedFiles()
      return true
    } catch {
      Logger.log(.error, error.localizedDescription)
      return false
    }
  }
}

// MARK: - Private

// E.g., ["2024": ["0101": 2, "0204": 1, ... ]]
private typealias FileType = [String: [String: Int]]

private extension HolidayManager {
  enum Constants {
    static let directoryName = "Holidays"
    static let fileExtension = "json"
    static let endpoint = "https://raw.githubusercontent.com/Tbxhs/PureBar/main/PureBarMac/Resources/Holidays/mainland-china.json"
  }

  var defaultDirectory: URL? {
    Bundle.main.url(forResource: Constants.directoryName, withExtension: nil)
  }

  var cachesDirectory: URL {
    URL.cachesDirectory.appending(path: Constants.directoryName, directoryHint: .isDirectory)
  }

  func ensureDirectory(_ directory: URL) {
    guard !FileManager.default.fileExists(atPath: directory.path()) else {
      return
    }

    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    } catch {
      Logger.log(.error, error.localizedDescription)
    }
  }

  func contentsOf(directory: URL) -> [FileType]? {
    guard let files = try? FileManager.default.contentsOfDirectory(atPath: directory.path()) else {
      Logger.log(.error, "Failed to get contents from directory: \(directory)")
      return nil
    }

    return files.compactMap {
      contentsOf(file: directory.appending(
        path: $0,
        directoryHint: .notDirectory
      ))
    }
  }

  func contentsOf(file url: URL) -> FileType? {
    // Basically to filter out unexpected files, e.g., .DS_Store
    guard url.pathExtension.lowercased() == Constants.fileExtension else {
      return nil
    }

    guard let data = try? Data(contentsOf: url) else {
      Logger.log(.error, "Failed to read file: \(url)")
      return nil
    }

    guard let contents = try? JSONSerialization.jsonObject(with: data) as? FileType else {
      Logger.log(.error, "Failed to decode the data file")
      return nil
    }

    return contents
  }
}
