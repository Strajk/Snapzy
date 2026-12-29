//
//  L10n+VideoFrame.swift
//  Snapzy
//
//  Strings for copying, saving and annotating a Video Editor frame.
//

import Foundation

extension L10n {
  nonisolated enum VideoFrame {
    static let copy = L10n.string(
      "video-frame.copy",
      defaultValue: "Copy Frame",
      comment: "Video Editor action and shortcut name: copy the current video frame as an image"
    )
    static let save = L10n.string(
      "video-frame.save",
      defaultValue: "Save Frame",
      comment: "Video Editor action and shortcut name: save the current video frame as a screenshot"
    )
    static let annotate = L10n.string(
      "video-frame.annotate",
      defaultValue: "Annotate Frame",
      comment: "Video Editor action and shortcut name: open the current video frame in Annotate"
    )
    static let copyDescription = L10n.string(
      "video-frame.copy-description",
      defaultValue: "Copies the frame under the playhead as it will look in the exported video.",
      comment: "Shortcut settings description for Copy Frame"
    )
    static let saveDescription = L10n.string(
      "video-frame.save-description",
      defaultValue: "Saves the frame under the playhead as a screenshot.",
      comment: "Shortcut settings description for Save Frame"
    )
    static let annotateDescription = L10n.string(
      "video-frame.annotate-description",
      defaultValue: "Opens the frame under the playhead in Annotate as a new capture.",
      comment: "Shortcut settings description for Annotate Frame"
    )
    static let menu = L10n.string(
      "video-frame.menu",
      defaultValue: "Current Frame",
      comment: "VoiceOver label of the Video Editor button that opens the frame menu"
    )
    static let menuHelp = L10n.string(
      "video-frame.menu-help",
      defaultValue: "Copy, save, or annotate the current frame",
      comment: "Tooltip of the Video Editor button that opens the frame menu"
    )
    static let cancel = L10n.string(
      "video-frame.cancel",
      defaultValue: "Cancel Frame",
      comment: "Tooltip and VoiceOver label: stop rendering the current video frame"
    )
    static let copied = L10n.string(
      "video-frame.copied",
      defaultValue: "Frame copied",
      comment: "Toast after copying a video frame"
    )
    static let saved = L10n.string(
      "video-frame.saved",
      defaultValue: "Frame saved",
      comment: "Toast after saving a video frame"
    )
    static let noFrame = L10n.string(
      "video-frame.no-frame",
      defaultValue: "There is no video frame at the playhead.",
      comment: "Reason a video frame could not be captured"
    )

    static func failed(_ reason: String) -> String {
      L10n.format(
        "video-frame.failed",
        defaultValue: "Couldn't capture the frame. %@",
        comment: "Toast when a video frame could not be captured. %@ is the reason, a full sentence.",
        reason
      )
    }
  }
}
