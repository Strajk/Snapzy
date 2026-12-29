//
//  HistorySearchViewModel.swift
//  Snapzy
//
//  Reactive debounced search and background filtering for capture history
//

import Combine
import Foundation

@MainActor
final class HistorySearchViewModel: ObservableObject {
  @Published var searchText: String = ""
  @Published var selectedFilter: CaptureHistoryType? = nil
  @Published var selectedTimeFilter: HistoryFloatingTimeFilter = .all
  @Published private(set) var filteredRecords: [CaptureHistoryRecord] = []
  /// Excerpts for the filtered records that matched by their recognized text.
  @Published private(set) var textSnippets: [UUID: HistoryTextSnippet] = [:]

  private let store = CaptureHistoryStore.shared
  /// Serial: a slow text search must not finish after, and replace, a newer one.
  private let searchQueue = DispatchQueue(label: "com.snapzy.history.search", qos: .userInitiated)
  private var cancellables = Set<AnyCancellable>()

  init(
    searchTextPublisher: AnyPublisher<String, Never>? = nil,
    selectedFilterPublisher: AnyPublisher<CaptureHistoryType?, Never>? = nil,
    selectedTimeFilterPublisher: AnyPublisher<HistoryFloatingTimeFilter, Never>? = nil
  ) {
    let textSource = searchTextPublisher ?? $searchText.eraseToAnyPublisher()
    let filterSource = selectedFilterPublisher ?? $selectedFilter.eraseToAnyPublisher()
    let timeSource = selectedTimeFilterPublisher ?? $selectedTimeFilter.eraseToAnyPublisher()
    let textIndex = HistoryTextIndexer.shared.store
    // An open search picks up screenshots as they are read.
    let recordsSource = store.$records.combineLatest(
      HistoryTextIndexer.shared.contentDidChange
        .throttle(for: .seconds(1), scheduler: RunLoop.main, latest: true)
        .prepend(())
    ) { records, _ in records }

    Publishers.CombineLatest4(
      recordsSource,
      textSource
        .debounce(for: .milliseconds(150), scheduler: RunLoop.main)
        .removeDuplicates(),
      filterSource,
      timeSource
    )
    .receive(on: searchQueue)
    .map { records, searchText, selectedFilter, selectedTimeFilter in
      let query = HistoryTextQuery(searchText)
      let now = Date()
      
      let candidates = records.filter { record in
        let matchesType = selectedFilter == nil || record.captureType == selectedFilter
        let matchesTime = selectedTimeFilter == .all || selectedTimeFilter.includes(record.capturedAt, relativeTo: now)
        return matchesType && matchesTime
      }
      return HistoryTextSearch.run(query, in: candidates, index: textIndex)
    }
    .receive(on: RunLoop.main)
    .sink { [weak self] result in
      guard let self else { return }
      if textSnippets != result.snippets { textSnippets = result.snippets }
      if filteredRecords != result.records { filteredRecords = result.records }
    }
    .store(in: &cancellables)
  }
}
