//
//  L10n+RecordingCountdown.swift
//  Snapzy
//
//  Localized strings for the countdown before a screen recording.
//

import Foundation

extension L10n {
  enum RecordingCountdown {
    nonisolated static let section = L10n.string(
      "recording-countdown.section",
      defaultValue: "Countdown",
      comment: "Recording toolbar options section for the wait before a recording starts"
    )

    nonisolated static func secondsShort(_ seconds: Int) -> String {
      L10n.format(
        "recording-countdown.seconds-short",
        defaultValue: "%d s",
        comment: "Short countdown length on a small button. %d is the number of seconds.",
        seconds
      )
    }

    nonisolated static let settingTitle = L10n.string(
      "recording-countdown.setting-title",
      defaultValue: "Countdown before recording",
      comment: "Setting title for the wait before a recording starts"
    )

    nonisolated static let settingDescription = L10n.string(
      "recording-countdown.setting-description",
      defaultValue: "Gives you time to get ready after pressing Record. Return starts right away, Esc goes back.",
      comment: "Setting description for the wait before a recording starts"
    )

    nonisolated static let startNow = L10n.string(
      "recording-countdown.start-now",
      defaultValue: "Start Now",
      comment: "Button that skips the rest of the recording countdown"
    )

    nonisolated static let menuStartNow = L10n.string(
      "recording-countdown.menu-start-now",
      defaultValue: "Start Recording Now",
      comment: "Menu bar item that skips the rest of the recording countdown"
    )

    nonisolated static let menuCancel = L10n.string(
      "recording-countdown.menu-cancel",
      defaultValue: "Cancel Recording Countdown",
      comment: "Menu bar item that cancels the recording countdown"
    )

    nonisolated static func startsIn(_ seconds: Int) -> String {
      L10n.format(
        "recording-countdown.starts-in",
        defaultValue: "Recording starts in: %d",
        comment: "VoiceOver text of the recording countdown. %d is the number of seconds left.",
        seconds
      )
    }

    nonisolated static let windowClosed = L10n.string(
      "recording-countdown.window-closed",
      defaultValue: "Recording not started: the window was closed.",
      comment: "Message when the window to record closes during the countdown"
    )

    nonisolated static let windowHidden = L10n.string(
      "recording-countdown.window-hidden",
      defaultValue: "Recording not started: the window is not on screen.",
      comment: "Message when the window to record is minimized or hidden when the countdown ends"
    )

    nonisolated static let displayRemoved = L10n.string(
      "recording-countdown.display-removed",
      defaultValue: "Recording not started: the display was disconnected.",
      comment: "Message when the display to record is unplugged during the countdown"
    )

    nonisolated static let displayChanged = L10n.string(
      "recording-countdown.display-changed",
      defaultValue: "Recording not started: the display settings changed. Check the area and try again.",
      comment: "Message when the display to record changes resolution or position during the countdown"
    )
  }
}
