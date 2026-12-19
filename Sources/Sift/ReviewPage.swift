import SwiftUI
import SiftCore

@MainActor
struct ReviewPage: View {
    let model: Model
    @State private var expanded = Set<String>()

    var body: some View {
        if model.moving || model.scanning {
            progress
        } else if let issue = model.issue {
            VStack(spacing: 18) {
                Spacer()
                Glyph(symbol: "folder.badge.questionmark", color: .copper, size: 56)
                Text("Unable to scan").font(.title2.bold())
                Text(issue).captionStyle().multilineTextAlignment(.center).padding(.horizontal)
                Spacer()
                Primary(label: "Try again", symbol: "arrow.clockwise") { model.start(model.scan) }
            }
        } else if model.page == .receipt {
            results
        } else if model.page == .confirm {
            confirmation
        } else {
            listing
        }
    }

    private var progress: some View {
        VStack(spacing: 16) {
            Spacer()
            ProgressView().controlSize(.large)
            Text(model.moving ? "Moving to Trash…" : "Scanning…")
                .font(.system(size: 19, weight: .semibold, design: .rounded))
            Text(model.moving ? "Checking that each item is still unchanged." : model.scan.detail)
                .captionStyle().multilineTextAlignment(.center)
            if !model.moving {
                Button("Cancel scan") { model.home() }.controlSize(.large)
            }
            Spacer()
        }
    }

    private var listing: some View {
        let chosen = model.chosen
        let items = model.review.items
        let available = items.filter { !model.isOpen($0) }
        let size = chosen.reduce(0) { $0 + $1.bytes }
        return VStack(spacing: 12) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if let report = model.review.downloads {
                        downloads(report)
                    } else {
                        storage(items, available)
                    }
                    if items.isEmpty {
                        empty
                    }
                    if model.scan == .storage || model.scan == .cleanup {
                        Shortcut(symbol: "arrow.down.doc.fill", color: .ocean, title: "Large downloads",
                                 detail: "Review files of 100 MB or more") { model.start(.large) }
                            .card().disabled(!chosen.isEmpty)
                            .help(chosen.isEmpty ? "Check Downloads" : "Finish or clear this selection first")
                    }
                }.padding(1)
            }
            if items.isEmpty {
                Primary(label: "Done", symbol: "checkmark") { model.home() }
            } else {
                HStack {
                    Text("\(chosen.count) selected").captionStyle()
                    Spacer()
                    Text(bytes(size)).fontWeight(.semibold).monospacedDigit()
                }.padding(.horizontal, 3)
                Primary(label: "Review selection", symbol: "checklist") { model.page = .confirm }
                    .disabled(chosen.isEmpty)
            }
        }
    }

    @ViewBuilder
    private func storage(_ items: [Candidate], _ available: [Candidate]) -> some View {
        let report = model.review.storage
        let isBrowser = model.scan == .browser
        let all = !available.isEmpty && available.allSatisfy { model.selected.contains($0.id) }
        HStack {
            Text("\(bytes(items.reduce(0) { $0 + $1.bytes })) found")
                .font(.system(size: 18, weight: .bold, design: .rounded))
            Spacer()
            if !available.isEmpty {
                Button(all ? "Deselect all" : "Select available") {
                    model.selected = all ? [] : Set(available.map(\.id))
                }.buttonStyle(.link)
            }
        }
        Text(isBrowser ? "Only web and media caches. Cookies, passwords, history and bookmarks stay in place."
             : model.scan == .storage ? "Selected app caches and logs older than 30 days."
             : "App caches and logs over 30 days old, plus browser caches of any age.")
            .captionStyle().fixedSize(horizontal: false, vertical: true)
        if items.count != available.count {
            Note(text: "Quit the open apps listed below, then rescan to include their caches.",
                 symbol: "lock", tint: .copper)
        }
        ForEach(report.groups) { group in
            groupCard(group)
        }
        if !report.warnings.isEmpty {
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(report.warnings, id: \.self) { Note(text: $0) }
                }.padding(.top, 6)
            } label: {
                Label("Scan notes (\(report.warnings.count))", systemImage: "info.circle")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.copper)
            }.padding(10).card(11)
        }
    }

    private func groupCard(_ group: StorageGroup) -> some View {
        let ids = Set(group.items.map(\.id))
        let count = ids.intersection(model.selected).count
        let locked = !model.openBundles.isDisjoint(with: group.bundleIDs)
        let open = expanded.contains(group.id)
        let details = quantity(group.fileCount, "file") + (locked ? "  ·  App open" : "")
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    if count == ids.count { model.selected.subtract(ids) } else { model.selected.formUnion(ids) }
                } label: {
                    check(count == ids.count, partial: count > 0 && count < ids.count, locked: locked)
                }
                .buttonStyle(.plain).disabled(locked)
                .accessibilityLabel("\(group.name), \(count) selected")
                Button {
                    if open { expanded.remove(group.id) } else { expanded.insert(group.id) }
                } label: {
                    HStack(spacing: 7) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(group.name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                            Text(details).font(.system(size: 11.5)).foregroundStyle(locked ? Color.copper : Color.muted)
                        }
                        Spacer(minLength: 2)
                        Text(bytes(group.bytes)).fontWeight(.medium).fixedSize()
                        Image(systemName: open ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.muted)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }.padding(13)
            if open {
                ForEach(group.items) { item in
                    Divider().padding(.leading, 12)
                    row(.storage(group, item))
                }
            }
        }.card(12)
    }

    @ViewBuilder
    private func downloads(_ report: DownloadReport) -> some View {
        let safety = model.scan == .safety
        let detected = report.items.filter(\.detected).count
        VStack(alignment: .leading, spacing: 8) {
            if safety {
                HStack {
                    Text("\(detected) \(detected == 1 ? "match" : "matches")")
                        .foregroundStyle(detected > 0 ? Color.coral : Color.ink)
                    Text("·").foregroundStyle(Color.muted)
                    Text("\(report.items.count - detected) to review")
                }.font(.system(size: 18, weight: .bold, design: .rounded))
                Text("Review flags indicate file types worth checking. This scan can miss threats and cannot remove a running infection.")
                    .captionStyle().fixedSize(horizontal: false, vertical: true)
            } else {
                Text("\(bytes(report.items.reduce(0) { $0 + $1.bytes })) found").font(.system(size: 18, weight: .bold, design: .rounded))
            }
            Note(text: "\(report.note) \(report.inspected) inspected, \(report.skipped) skipped.", symbol: "info.circle")
        }
        ForEach(report.items) { item in row(.download(item)).card(12) }
    }

    private var empty: some View {
        VStack(spacing: 9) {
            Glyph(symbol: "doc.text.magnifyingglass", color: .tide, size: 41)
            Text("No items to review").fontWeight(.semibold)
            Text(model.scan == .safety ? "Only the files covered by this scan were checked." :
                    "No eligible files were found in accessible locations.")
                .captionStyle().multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity).padding(19).card()
    }

    private func check(_ on: Bool, partial: Bool = false, locked: Bool = false) -> some View {
        Image(systemName: locked ? "lock.fill" : partial ? "minus.square.fill" : on ? "checkmark.square.fill" : "square")
            .font(.system(size: locked ? 14 : 17))
            .foregroundStyle(locked ? Color.muted : on || partial ? Color.tide : Color.muted)
            .frame(width: 21, height: 24).contentShape(Rectangle())
    }

    private func row(_ item: Candidate) -> some View {
        let on = model.selected.contains(item.id)
        let locked = model.isOpen(item)
        let path = (item.id as NSString).abbreviatingWithTildeInPath
        return HStack(spacing: 8) {
            Button {
                if on { model.selected.remove(item.id) } else { model.selected.insert(item.id) }
            } label: {
                HStack(alignment: .center, spacing: 9) {
                    check(on, locked: locked)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.name).lineLimit(2).truncationMode(.middle).fontWeight(.medium)
                        if case let .download(file) = item, model.scan == .safety {
                            Text(file.reason).font(.system(size: 12))
                                .foregroundStyle(file.detected ? Color.coral : Color.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        } else if case .storage = item {
                            Text(path).lineLimit(1).truncationMode(.middle).captionStyle()
                        }
                        Text(bytes(item.bytes) + (locked ? " · App open" : "")).captionStyle()
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(locked).accessibilityValue(on ? "Selected" : "Unselected")
            IconButton(symbol: "folder", label: "Reveal in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            }
        }.padding(.vertical, 10).padding(.horizontal, 12)
    }

    private var confirmation: some View {
        let chosen = model.chosen
        let total = bytes(chosen.reduce(0) { $0 + $1.bytes })
        return VStack(alignment: .leading, spacing: 12) {
            Text("Move \(quantity(chosen.count, "item")) to Trash?")
                .font(.system(size: 19, weight: .bold, design: .rounded))
            Note(text: "Selected size is \(total). Empty Trash in Finder to reclaim space.")
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(chosen) { item in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(item.name).fontWeight(.semibold).fixedSize(horizontal: false, vertical: true)
                            if case .storage = item {
                                Text((item.id as NSString).abbreviatingWithTildeInPath)
                                    .captionStyle().fixedSize(horizontal: false, vertical: true)
                            }
                            Text(bytes(item.bytes)).captionStyle()
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(12).card(12)
                    }
                }.padding(1)
            }
            Primary(label: "Move to Trash", symbol: "trash", destructive: true) { model.moveToTrash() }
                .disabled(chosen.isEmpty)
            Button("Cancel") { model.page = .review }
                .buttonStyle(.plain).frame(maxWidth: .infinity).keyboardShortcut(.cancelAction)
        }
    }

    private var results: some View {
        let receipt = model.receipt
        return VStack(spacing: 14) {
            Glyph(symbol: receipt.skipped.isEmpty ? "checkmark" : "info", color: receipt.skipped.isEmpty ? .tide : .copper, size: 56)
            Text("\(quantity(receipt.moved.count, "item")) moved to Trash")
                .font(.system(size: 19, weight: .bold, design: .rounded))
            if !receipt.moved.isEmpty {
                Text("Empty Trash in Finder to reclaim up to \(bytes(receipt.bytes)). Review everything in Trash before emptying it.")
                    .captionStyle().multilineTextAlignment(.center)
                Button("Show in Trash") { NSWorkspace.shared.activateFileViewerSelecting(receipt.moved) }
            }
            if !receipt.skipped.isEmpty {
                Text("\(receipt.skipped.count) skipped").fontWeight(.semibold)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 7) {
                        ForEach(Array(receipt.skipped.enumerated()), id: \.offset) { _, detail in Note(text: detail) }
                    }
                }
            }
            Spacer(minLength: 0)
            Primary(label: "Done", symbol: "checkmark") { model.home() }
        }
    }
}
