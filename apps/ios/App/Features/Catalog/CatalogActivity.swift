import AIOBooksKit
import SwiftUI

@MainActor func catalogTransferLabel(_ release: Release, catalog: CatalogController) -> String {
  if let job = catalog.job(for: release) {
    if job.active {
      if let progress = job.progress { return catalogPercent(progress) + " % ↓" }
      return job.detail.hasPrefix("NZB") ? "Fetching NZB …" : "Connecting …"
    }
    return job.committed == true ? "Saved ✓" : "Try again"
  }
  return catalog.transferBusy(release) ? "Connecting …" : "Download"
}

private func catalogPercent(_ value: Double) -> String {
  value.rounded().formatted(.number.precision(.fractionLength(0)).locale(Locale(identifier: "en_US")))
}

struct CatalogJobProgress: View {
  @Environment(\.accent) private var accent
  let job: Job
  @Environment(\.scenePhase) private var phase
  @Environment(\.effectsPaused) private var effectsPaused
  @State private var visible = false
  @Environment(\.reducedMotion) private var reduce

  var body: some View {
    if let progress = job.progress, progress.isFinite {
      ProgressView(value: min(100, max(0, progress)), total: 100)
        .animation(reduce ? nil : .easeInOut(duration: 0.30), value: progress)
        .accessibilityLabel(job.status)
        .accessibilityValue(catalogPercent(progress) + "%")
    } else {
      GeometryReader { geometry in
        if reduce || effectsPaused || phase != .active || !visible {
          pendingBar(width: geometry.size.width, phase: 0.5)
        } else {
          TimelineView(.animation(minimumInterval: 1.0 / 30)) { tick in
            let time = tick.date.timeIntervalSinceReferenceDate
            pendingBar(width: geometry.size.width, phase: time.truncatingRemainder(dividingBy: 1.4) / 1.4)
          }
        }
      }
      .frame(height: 4)
      .onScrollVisibilityChange(threshold: 0.01) { visible = $0 }
      .onDisappear { visible = false }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(job.status)
      .accessibilityValue("In progress")
    }
  }

  private func pendingBar(width: CGFloat, phase: Double) -> some View {
    let segment = width * 0.28
    return Capsule().fill(.primary.opacity(0.10))
      .overlay(alignment: .leading) {
        Capsule().fill(accent).frame(width: segment)
          .offset(x: (width + segment) * phase - segment)
      }
      .clipShape(Capsule())
  }
}

struct ActivityView: View {
  @Environment(\.accent) private var accent
  @Environment(AppModel.self) private var model
  @Environment(\.canvasColor) private var canvas
  @State private var deleting: Job?

  var body: some View {
    let catalog = model.catalog
    let active = catalog.jobs.count(where: \.active)
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        if catalog.jobs.isEmpty {
          if let error = catalog.jobError {
            ErrorView(message: error) { Task { await catalog.refreshJobs(model) } }
          } else if !catalog.jobsLoaded {
            LoadingView().frame(minHeight: 140)
          } else {
            ContentUnavailableView {
              Label("No imports yet", systemImage: "arrow.down.circle")
            } actions: {
              Button("Browse Discovery") { model.router.tab = .discovery }.buttonStyle(.glass)
            }
          }
        } else {
          Text("\(active) active · \(catalog.jobs.count - active) finished")
            .font(.subheadline).foregroundStyle(.secondary)
          if let error = catalog.jobError {
            ErrorView(message: error) { Task { await catalog.refreshJobs(model) } }
          }
          LazyVStack(alignment: .leading, spacing: 12) {
            ForEach(catalog.jobs, id: \.id) { job in jobRow(job) }
          }
        }
      }
      .padding(16).frame(maxWidth: AdaptiveLayout.readableWidth).frame(maxWidth: .infinity)
    }
    .background { canvas }
    .navigationTitle("Activity")
    .task { await catalog.refreshJobs(model) }
    .refreshable { await catalog.refreshJobs(model) }
    .pauseEffects(deleting != nil)
    .confirmationDialog("Delete files?", isPresented: Binding(
      get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
      titleVisibility: .visible, presenting: deleting
    ) { job in
      Button("Delete", role: .destructive) { Task { await catalog.act(.delete, on: job, model: model) } }
      Button("Cancel", role: .cancel) {}
    } message: { job in
      Text("“\(job.title)” is removed from the server. This cannot be undone.")
    }
  }

  private func jobRow(_ job: Job) -> some View {
    let failed = job.status.range(of: "fail|error|cancel|interrupt", options: [.regularExpression, .caseInsensitive]) != nil
    let icon = job.active ? "arrow.down.circle.fill" : failed ? "exclamationmark.circle.fill" : "checkmark.circle.fill"
    return VStack(alignment: .leading, spacing: 11) {
      HStack(alignment: .top, spacing: 12) {
        Image(systemName: icon)
          .font(.title2).foregroundStyle(job.active ? accent : failed ? .orange : .green)
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 5) {
          Text(job.title).font(.headline)
          Text([job.status, job.detail, job.progress.map { catalogPercent($0) + "%" } ?? ""]
            .filter { !$0.isEmpty }.joined(separator: " · "))
            .font(.subheadline).foregroundStyle(.secondary)
            .accessibilityAddTraits(.updatesFrequently)
          if job.active { CatalogJobProgress(job: job) }
        }.frame(maxWidth: .infinity, alignment: .leading)
      }
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 8) { jobButtons(job) }
        VStack(alignment: .leading, spacing: 8) { jobButtons(job) }
      }
      .buttonStyle(.bordered).buttonBorderShape(.capsule)
      .disabled(model.catalog.jobActions.contains(job.id))
    }
    .padding(14).frame(maxWidth: .infinity, alignment: .leading)
    .quietCard()
  }

  @ViewBuilder private func jobButtons(_ job: Job) -> some View {
    if job.committed == true {
      Button("Open in Library") { Task { await model.openLibrary(folder: job.title) } }
    }
    if job.active {
      if job.committed != true, job.cancel != true {
        Button("Cancel") { Task { await model.catalog.act(.cancel, on: job, model: model) } }
      }
    } else {
      Button("Dismiss") { Task { await model.catalog.act(.dismiss, on: job, model: model) } }
      if job.committed == true {
        Button("Delete files", role: .destructive) { deleting = job }
      }
    }
  }
}
