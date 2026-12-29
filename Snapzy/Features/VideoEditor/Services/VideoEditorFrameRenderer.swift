//
//  VideoEditorFrameRenderer.swift
//  Snapzy
//
//  Renders one frame of the edited video at export resolution, from the export's own composition.
//

import AVFoundation
import CoreGraphics
import Foundation

/// The frame the player shows, named so the export composition can find the same one.
nonisolated enum VideoEditorFrameTarget: Equatable {
  /// A frame of a clip's own file.
  case clip(id: UUID, sourceTime: CMTime)
  /// A moment of the exported video: speed preview, or black screen without a clip.
  case output(CMTime)
}

extension VideoEditorState {
  /// The frame on screen. Pauses playback, so there is exactly one.
  ///
  /// The playhead is rounded to 1/600 s and trails a playing video, which is enough to land on the
  /// neighbouring frame. Once the player is parked at the playhead, its own time decides.
  func frameTargetAtPlayhead() -> VideoEditorFrameTarget? {
    guard !isGIF, !placements.isEmpty else { return nil }
    if isPlaying || playbackState.shuttleRate != 0 { pause() }
    if activePlacement == nil, !showsBlackScreen(at: CMTimeGetSeconds(currentTime)) {
      // A trim passed the parked playhead: the preview still shows footage the export dropped.
      seek(to: currentTime)
    }
    let seconds = CMTimeGetSeconds(currentTime)

    guard let placement = activePlacement else {
      return blackScreenOutputTime(at: seconds)
        .map { .output(CMTime(seconds: $0, preferredTimescale: 1_000_000)) }
    }
    let playerTime = player.currentTime()

    if player.currentItem?.asset is AVComposition, let sequence = playbackSequenceTime(atTimeline: seconds) {
      // The speed preview is one composition in output time, laid out like the export.
      let output = CMTime(seconds: sequenceMap.toOutput(sequence), preferredTimescale: 600)
      let tick = 1.0 / 1200
      let slack = tick + tick / sequenceMap.rate(atSequence: sequence) + 0.0001
      return .output(Self.time(output, orParked: playerTime, within: slack))
    }

    let source = CMTime(seconds: placement.sourceTime(at: seconds), preferredTimescale: 600)
    let isParkedOnClip = player.currentItem?.asset === clipAsset(for: placement.clip)
    return .clip(
      id: placement.clip.id,
      sourceTime: isParkedOnClip ? Self.time(source, orParked: playerTime, within: 0.001) : source
    )
  }

  /// `playerTime` when it is the same moment as `target`; otherwise a seek is still landing.
  private static func time(_ target: CMTime, orParked playerTime: CMTime, within slack: TimeInterval) -> CMTime {
    guard playerTime.isNumeric, abs(CMTimeGetSeconds(playerTime) - CMTimeGetSeconds(target)) <= slack else {
      return target
    }
    return playerTime
  }

  /// Output time of a playhead over black: a gap before a clip, or audio past the last clip.
  private func blackScreenOutputTime(at seconds: TimeInterval) -> TimeInterval? {
    if let next = clipAfterGap(at: seconds), let gap = next.gap,
       let playable = playbackPlacements.first(where: { $0.clip.id == next.clip.id }) {
      let offset = max(0, seconds - gap.lowerBound)
      return sequenceMap.toOutput(playable.start - next.clip.blackGap + offset)
    }
    guard showsBlackScreen(at: seconds) else { return nil }
    return sequenceMap.outputDuration + max(0, seconds - lastActiveVideoEnd)
  }
}

@MainActor
enum VideoEditorFrameRenderer {
  enum FrameError: LocalizedError {
    case noFrame

    var errorDescription: String? { L10n.VideoFrame.noFrame }
  }

  /// Render `target` at full export size. Decoding and compositing run on AVFoundation's queues;
  /// cancelling the task cancels them.
  static func render(_ target: VideoEditorFrameTarget, from snapshot: VideoEditorExportSnapshot) async throws -> CGImage {
    // A plain export copies the source without the compositor, so its frames keep the source's colors.
    if case .clip(_, let sourceTime) = target, !VideoEditorExporter.needsComposition(snapshot) {
      let range = CMTimeRange(start: snapshot.trimStart, end: snapshot.trimEnd)
      let scaling = try await VideoEditorExporter.makeScalingComposition(for: snapshot, timeRange: range)
      return try await image(at: sourceTime, of: snapshot.asset, videoComposition: scaling)
    }

    var snapshot = snapshot
    // A picture has no sound; skip synthesizing the click lane for the whole video.
    snapshot.clickSoundTimes = []
    let render = try await VideoEditorExporter.makeRenderComposition(for: snapshot)
    let time = compositionTime(of: target, in: render, snapshot: snapshot)
    return try await image(at: time, of: render.composition, videoComposition: render.videoComposition)
  }

  private static func image(
    at time: CMTime,
    of asset: AVAsset,
    videoComposition: AVVideoComposition?
  ) async throws -> CGImage {
    try Task.checkCancellation()
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    generator.videoComposition = videoComposition
    let image = try await withTaskCancellationHandler {
      try await generator.image(at: time).image
    } onCancel: {
      generator.cancelAllCGImageGeneration()
    }
    try Task.checkCancellation()
    return image
  }

  // MARK: - Time

  private static func compositionTime(
    of target: VideoEditorFrameTarget,
    in render: VideoEditorExporter.RenderComposition,
    snapshot: VideoEditorExportSnapshot
  ) -> CMTime {
    let lastTick = CMTimeSubtract(render.timeRange.end, CMTime(value: 1, timescale: 6000))
    let time: CMTime
    switch target {
    case .output(let output):
      time = output
    case .clip(let id, let sourceTime):
      let playable = snapshot.playbackPlacements.first { $0.clip.id == id }
      let expected = playable.map {
        snapshot.sequenceMap.toOutput($0.sequenceTime(atSource: CMTimeGetSeconds(sourceTime)))
      } ?? 0
      let mapped = compositionTime(
        ofSource: sourceTime,
        near: expected,
        in: render.clipTracks.flatMap(\.segments).filter { !$0.isEmpty }.map(\.timeMapping)
      ) ?? CMTime(seconds: expected, preferredTimescale: 1_000_000)
      let instruction = render.videoComposition.instructions.first as? ZoomVideoCompositionInstruction
      time = outsideBlack(mapped, ranges: instruction?.blackRanges ?? [])
    }
    return CMTimeMaximum(.zero, CMTimeMinimum(time, lastTick))
  }

  /// Where the composition plays `source`. Clip lengths are rounded to 1/600 s one by one when the
  /// composition is built, so after many cuts the calculated output time drifts by whole frames;
  /// the inserted segments know the real position.
  nonisolated static func compositionTime(
    ofSource source: CMTime,
    near expected: TimeInterval,
    in mappings: [CMTimeMapping]
  ) -> CMTime? {
    let rounding = 2.0 / 600
    let candidates = mappings.compactMap { mapping -> CMTime? in
      guard mapping.source.duration > .zero, mapping.target.duration > .zero else { return nil }
      let last = CMTimeSubtract(mapping.source.end, CMTime(value: 1, timescale: 6000))
      let inside = CMTimeMaximum(mapping.source.start, CMTimeMinimum(source, last))
      guard abs(CMTimeGetSeconds(CMTimeSubtract(inside, source))) <= rounding else { return nil }
      let offset = CMTimeSubtract(inside, mapping.source.start)
      if mapping.source.duration == mapping.target.duration {
        return CMTimeAdd(mapping.target.start, offset)
      }
      let scale = CMTimeGetSeconds(mapping.target.duration) / CMTimeGetSeconds(mapping.source.duration)
      // Rounded up: a hair before a frame's start is the previous frame.
      let scaled = CMTime(value: CMTimeValue((CMTimeGetSeconds(offset) * scale * 1_000_000).rounded(.up)), timescale: 1_000_000)
      return CMTimeAdd(mapping.target.start, scaled)
    }
    return candidates.min {
      abs(CMTimeGetSeconds($0) - expected) < abs(CMTimeGetSeconds($1) - expected)
    }
  }

  /// The compositor's black ranges start and end half a millisecond early. A clip frame on such an
  /// edge would come out black although the preview shows the clip.
  nonisolated static func outsideBlack(_ time: CMTime, ranges: [Range<TimeInterval>]) -> CMTime {
    let seconds = CMTimeGetSeconds(time)
    guard let range = ranges.first(where: { $0.contains(seconds) }) else { return time }
    let nearest = seconds - range.lowerBound < range.upperBound - seconds
      ? range.lowerBound - 0.0001
      : range.upperBound + 0.0001
    return CMTime(seconds: max(0, nearest), preferredTimescale: 1_000_000)
  }
}
