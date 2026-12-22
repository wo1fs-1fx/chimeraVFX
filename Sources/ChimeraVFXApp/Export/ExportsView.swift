import SwiftUI
import VFXCore
import VFXRender

/// What is being exported, what waits, and what is done. Hangs from the ring in the top bar.
struct ExportsView: View {
    let model: AppModel

    var body: some View {
        let q = model.exports
        VStack(alignment: .leading, spacing: 0) {
            ForEach(q.running) { j in
                if j.id != q.running.first?.id { Line() }
                RunningExport(job: j) { q.stop(j) }.padding(14)
            }
            if !q.waiting.isEmpty {
                Line()
                VStack(alignment: .leading, spacing: 2) {
                    Label10("Next").padding(.bottom, 4)
                    ForEach(q.waiting) { j in
                        HStack { Text(j.name).font(Theme.font(12, 500).ui).foregroundStyle(Theme.text2.ui).lineLimit(1).truncationMode(.middle); Spacer(minLength: 6); IconButton("xmark", "Don’t export this one", size: 20, glyph: 9) { q.stop(j) } }
                    }
                }
                .padding(14)
            }
            if !q.finished.isEmpty {
                if !q.running.isEmpty { Line() }
                VStack(alignment: .leading, spacing: 4) {
                    HStack { Label10(q.hasFailed ? "Finished" : "Done"); Spacer(); LinkButton("Clear", size: 11) { q.clear(); if q.running.isEmpty { model.panels.over = nil } } }.padding(.trailing, -7)
                    ForEach(q.finished.reversed()) { FinishedExport(job: $0) }
                }
                .padding(14)
            }
            if q.jobs.isEmpty { Text("Nothing is being exported.").font(Theme.font(12, 450).ui).foregroundStyle(Theme.text3.ui).padding(16) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct RunningExport: View {
    let job: ExportQueue.Job
    let stop: () -> Void
    var body: some View {
        let c = job.project.comp(job.comp), r = Double(max(1, c?.width ?? 16)) / Double(max(1, c?.height ?? 9))
        VStack(alignment: .leading, spacing: 10) {
            ZStack {
                Theme.void.ui
                if job.settings.transparent, job.picture != nil { Checkers(size: 6).aspectRatio(r, contentMode: .fit) }
                if let i = job.picture { Image(decorative: i, scale: 2).resizable().aspectRatio(contentMode: .fit) } else if !job.settings.format.hasPicture { Image(systemName: "waveform").font(.system(size: 34, weight: .ultraLight)).foregroundStyle(Theme.accent.faded(0.6).ui) }
            }
            .frame(height: 164).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(job.name).font(Theme.font(12.5, 600).ui).foregroundStyle(Theme.text.ui).truncationMode(.middle)
                if let w = job.who { Text("by \(w)").font(Theme.font(11.5, 450).ui).foregroundStyle(Theme.text3.ui).frame(maxWidth: 110, alignment: .leading).fixedSize(horizontal: true, vertical: false) }
            }
            .lineLimit(1)
            GeometryReader { g in
                Capsule().fill(Theme.well.ui).overlay(alignment: .leading) { Capsule().fill(Theme.accent.ui).frame(width: max(5, g.size.width * job.progress)) }
            }
            .frame(height: 5).animation(.linear(duration: 0.2), value: job.progress)
            HStack(spacing: 6) {
                Text("\(Int(job.progress * 100)) %").font(Theme.digits(11.5, .medium).ui).foregroundStyle(Theme.text.ui)
                Text(job.isStopping ? "Stopping…" : (job.left.map(leftText) ?? (job.progress > 0.01 ? "" : job.steadies && job.progress == 0 ? "Finding out how the camera moved…" : "Starting…"))).font(Theme.digits(11.5).ui).foregroundStyle(Theme.text3.ui)
                Spacer()
                TextButton("Stop", height: 23, action: stop).disabled(job.isStopping)
            }
        }
    }
}

private struct FinishedExport: View {
    let job: ExportQueue.Job
    var body: some View {
        HStack(spacing: 4) {
            switch job.state {
            case .done(let r):
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(job.name).font(Theme.font(12, 540).ui).foregroundStyle(Theme.text.ui).truncationMode(.middle)
                    Text("\(ByteCountFormatter.string(fromByteCount: Int64(r.bytes), countStyle: .file)), \(shortText(r.seconds)), \(job.who.map { "by \($0)" } ?? "took \(shortText(r.took))")").font(Theme.digits(10.5).ui).foregroundStyle(Theme.text3.ui)
                }
                // Into a chat, a mail or a folder.
                .contentShape(Rectangle()).onDrag { NSItemProvider(object: job.url as NSURL) }
                Spacer(minLength: 4)
                if !r.problems.isEmpty { Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10)).foregroundStyle(Theme.warn.ui).help(Set(r.problems.values).sorted().joined(separator: "\n").typeset) }
                IconButton("folder", "Show in Finder", glyph: 11) { Finder.show([job.url]) }
                if job.settings.format != .png {
                    IconButton("play.fill", "Play", glyph: 10) { Finder.open(job.url) }
                    IconButton("square.and.arrow.up", "Share…", glyph: 11) { Finder.share(job.url) }
                }
            case .failed(let why):
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(job.name).font(Theme.font(12, 540).ui).foregroundStyle(Theme.bad.ui).truncationMode(.middle)
                    Text(why.typeset).font(Theme.font(10.5, 450).ui).foregroundStyle(Theme.text2.ui).lineLimit(8).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            default: EmptyView()
            }
        }
        .lineLimit(1).frame(minHeight: 32)
    }
}
