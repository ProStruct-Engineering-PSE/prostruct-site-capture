import CaptureModels
import PDFKit
import SwiftUI
import UIKit
import VisitFlow

// Drawing pins on screen (round 3, Part C). NEEDS DEVICE TEST (docs/DEVICE_TEST.md, "Check drawings").
// The rules live in CaptureKit (`DrawingPins`, `PinForm`, `PinClosing`, `PinGeometry`); nothing is decided here.
//
// - `DrawingsStepContent`: the "Check drawings" step, one card per downloaded drawing.
// - `PinDrawingScreen`: the drawing, full screen, with **Add pin**. It is opened by VisitScreen (Presenter.swift says
//   why), and the pin sheet opens from this screen, never from a row.
// - `PinPageView`: PDFKit shows the page (an image is shown as a one-page document, so both use the same code).
//   A tap is turned into fractions of the page by `PinGeometry`; a tap outside the page is refused.
// - `PinSheet`: pick the checklist item, then As drawn / Different / Can't verify, then the photo.

// MARK: the step

/// One card per downloaded drawing; one line when there is none.
struct DrawingsStepContent: View {
    let vm: VisitViewModel

    var body: some View {
        let files: [CachedFile] = vm.draft.project.projectNumber.flatMap { vm.app.cache.entry($0)?.files } ?? []
        let cards = DrawingPins.cards(files, in: vm.draft)
        if cards.isEmpty {
            Text(DrawingPins.noDrawingsLine).foregroundStyle(.secondary).padding(16)
                .frame(maxWidth: .infinity, alignment: .leading).card()
                .accessibilityIdentifier("no-drawings")
        }
        ForEach(cards) { c in
            Button { open(c, files) } label: {
                HStack(spacing: 12) {
                    TaskIcon(name: c.isPDF ? "doc.richtext" : "photo", status: c.pinCount > 0 ? .done : .todo)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(c.title).font(.headline).foregroundStyle(.primary)
                        Text(c.detail).font(.subheadline).foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    Text(DrawingPins.stepButton)
                        .font(.subheadline.weight(.semibold)).lineLimit(1).fixedSize()
                        .foregroundStyle(Color.white).padding(.horizontal, 14).frame(minHeight: 36)
                        .background(Brand.accent, in: Capsule())
                }
                .padding(14)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(CardPressStyle())
            .card()
            .accessibilityIdentifier("drawing-\(c.fileID)")
        }
    }

    private func open(_ c: DrawingCard, _ files: [CachedFile]) {
        guard let pn = vm.draft.project.projectNumber, let f = files.first(where: { $0.fileID == c.fileID }),
              let url = vm.app.cache.fileURL(pn, f) else {
            vm.show("This drawing is not on this device any more. Download the project again.", title: "Can't open")
            return
        }
        vm.drawing = DrawingRequest(file: f, url: url)
    }
}

// MARK: the drawing with its pins

/// A pin being added or edited (the sheet's item).
struct PinEdit: Identifiable {
    let id = UUID()
    let form: PinForm
}

struct PinDrawingScreen: View {
    let vm: VisitViewModel
    let request: DrawingRequest
    @State private var document: PDFDocument?
    @State private var loaded = false
    @State private var adding = false
    @State private var hint: String?
    @State private var editing: PinEdit?

    var body: some View {
        let pins = DrawingPins.pins(on: request.file.fileID, in: vm.draft)
        NavigationStack {
            Group {
                if let document {
                    PinPageView(document: document, pins: pins, adding: adding,
                                onTapPage: { page, place in tapped(page, place, document) },
                                onTapPin: { id in open(id, document) })
                        .ignoresSafeArea(edges: .bottom)
                } else if loaded {
                    ContentUnavailableView("Can't open this drawing", systemImage: "doc.questionmark",
                                           description: Text("Download the project again, or record with the other steps."))
                } else {
                    ProgressView()
                }
            }
            .navigationTitle(request.file.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { vm.drawing = nil } }
                ToolbarItem(placement: .primaryAction) {
                    Button(DrawingPins.addPinButton) { adding = true; hint = nil }
                        .bold().disabled(vm.isSealed || document == nil || adding)
                        .accessibilityIdentifier("add-pin")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    // Every pin by name: a second way to open one when its marker is small.
                    Menu {
                        ForEach(pins) { pin in
                            Button(DrawingPins.title(pin, in: vm.draft)) { if let document { open(pin.id, document) } }
                        }
                    } label: { Label("Pins", systemImage: "list.number") }
                    .disabled(pins.isEmpty)
                }
            }
            .safeAreaInset(edge: .top) {
                if adding {
                    HStack {
                        Text(hint ?? DrawingPins.tapHint).font(.subheadline.weight(.medium))
                        Spacer()
                        Button("Cancel") { adding = false; hint = nil }.frame(minHeight: 44)
                    }
                    .padding(.horizontal, 16)
                    .background(.bar)
                    .accessibilityIdentifier("pin-hint")
                }
            }
        }
        .tint(Brand.accent)
        .sheet(item: $editing, onDismiss: { vm.refresh() }) { e in PinSheet(vm: vm, form: e.form) }
        .onAppear {
            if !loaded {
                document = PinDocument.load(request.url, isPDF: request.file.isPDF)
                loaded = true
            }
        }
    }

    private func pinned(_ document: PDFDocument) -> PinnedDrawing {
        DrawingPins.pinned(request.file, pages: document.pageCount > 0 ? document.pageCount : nil)
    }

    /// A tap while adding: on the page, the sheet opens for a new pin there; outside the page, nothing is made.
    private func tapped(_ page: Int, _ place: PinGeometry.Fraction?, _ document: PDFDocument) {
        guard let place, page >= 1 else { hint = DrawingPins.outsideHint; return }
        adding = false
        hint = nil
        editing = PinEdit(form: PinForm(drawing: pinned(document), page: page, at: place))
    }

    private func open(_ pinID: String, _ document: PDFDocument) {
        guard let pin = vm.draft.pins.first(where: { $0.id == pinID }) else { return }
        adding = false
        hint = nil
        editing = PinEdit(form: PinForm(editing: pin, drawing: pinned(document)))
    }
}

/// A downloaded drawing as a PDFKit document. An image becomes a one-page document, so its page is the image.
enum PinDocument {
    static func load(_ url: URL, isPDF: Bool) -> PDFDocument? {
        if isPDF { return PDFDocument(url: url) }
        guard let image = UIImage(contentsOfFile: url.path), let page = PDFPage(image: image) else { return nil }
        let doc = PDFDocument()
        doc.insert(page, at: 0)
        return doc
    }
}

/// PDFKit's viewer with numbered pin markers and taps. The markers are annotations (notes PDFKit draws on a page),
/// so they stay on their place at every zoom; their size is set again at each zoom so they stay 34 pt on screen. Nothing is ever written into the downloaded file.
struct PinPageView: UIViewRepresentable {
    let document: PDFDocument
    let pins: [DrawingPin]
    let adding: Bool
    /// Page number (1 = first) and the place, or nil when the tap was outside every page.
    let onTapPage: (Int, PinGeometry.Fraction?) -> Void
    let onTapPin: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> PDFView {
        let v = PDFView()
        v.autoScales = true
        v.displayMode = .singlePageContinuous
        v.displayDirection = .vertical
        v.document = document
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
        tap.delegate = context.coordinator
        v.addGestureRecognizer(tap)
        context.coordinator.showPins(in: v)
        context.coordinator.watchZoom(of: v)
        return v
    }

    func updateUIView(_ v: PDFView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.showPins(in: v)
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: PinPageView
        private var shown: [PinMarker] = []
        /// Removed in deinit, which is not on the main actor; only ever set on the main actor.
        nonisolated(unsafe) private var zoomObserver: NSObjectProtocol?

        init(_ parent: PinPageView) { self.parent = parent }

        deinit { if let zoomObserver { NotificationCenter.default.removeObserver(zoomObserver) } }

        /// Markers keep one size on screen: drawn again whenever the zoom changes.
        func watchZoom(of v: PDFView) {
            zoomObserver = NotificationCenter.default.addObserver(forName: .PDFViewScaleChanged, object: v, queue: .main) {
                [weak self, weak v] _ in
                Task { @MainActor in if let self, let v { self.showPins(in: v) } }
            }
        }

        /// Draw one numbered marker per pin, centred on the place the engineer tapped, `PinGeometry.markerScreenSide`
        /// points wide on screen whatever the zoom.
        func showPins(in v: PDFView) {
            for a in shown { a.page?.removeAnnotation(a) }
            shown = []
            guard let doc = v.document else { return }
            let side = CGFloat(PinGeometry.markerSide(screenScale: Double(v.scaleFactor)))
            for pin in parent.pins {
                guard let found = spot(of: pin, in: doc) else { continue }
                let (page, centre) = found
                let rect = CGRect(x: centre.x - side / 2, y: centre.y - side / 2, width: side, height: side)
                let a = PinMarker(bounds: rect, forType: .square, withProperties: nil)
                a.number = pin.number
                a.fill = UIColor(named: "AccentColor") ?? UIColor.systemGreen
                a.userName = pin.id
                page.addAnnotation(a)
                shown.append(a)
            }
        }

        /// A pin's page and its centre in page units, or nil when it is not on a page of this document.
        private func spot(of pin: DrawingPin, in doc: PDFDocument) -> (PDFPage, CGPoint)? {
            guard pin.page >= 1, pin.page <= doc.pageCount, let page = doc.page(at: pin.page - 1) else { return nil }
            let box: CGRect = page.bounds(for: .cropBox)
            guard let c = PinGeometry.pdfPoint(PinGeometry.Fraction(x: pin.xFrac, y: pin.yFrac), boxX: Double(box.minX),
                                               boxY: Double(box.minY), boxWidth: Double(box.width),
                                               boxHeight: Double(box.height), rotation: page.rotation) else { return nil }
            return (page, CGPoint(x: c.x, y: c.y))
        }

        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard let v = g.view as? PDFView, let doc = v.document else { return }
            let location: CGPoint = g.location(in: v)
            // A tap within 22 pt of a pin opens it (also while adding: a pin is not dropped on top of another by
            // mistake). Measured on screen, so it is the same at every zoom.
            let onScreen: [(id: String, x: Double, y: Double)] = parent.pins.compactMap { pin -> (id: String, x: Double, y: Double)? in
                guard let found = spot(of: pin, in: doc) else { return nil }
                let p = v.convert(found.1, from: found.0)
                return (pin.id, Double(p.x), Double(p.y))
            }
            if let id = PinGeometry.pin(atX: Double(location.x), y: Double(location.y), among: onScreen) {
                parent.onTapPin(id)
                return
            }
            guard let page = v.page(for: location, nearest: false) else {
                if parent.adding { parent.onTapPage(0, nil) }
                return
            }
            let point: CGPoint = v.convert(location, to: page)
            guard parent.adding else { return }
            let box: CGRect = page.bounds(for: .cropBox)
            let place = PinGeometry.fraction(pdfX: Double(point.x), pdfY: Double(point.y), boxX: Double(box.minX),
                                             boxY: Double(box.minY), boxWidth: Double(box.width),
                                             boxHeight: Double(box.height), rotation: page.rotation)
            parent.onTapPage(doc.index(for: page) + 1, place)
        }

        /// PDFKit has its own tap handling (links, text): let ours run next to it.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }
    }
}

/// One pin marker: a filled circle with the pin's number in the system font (sans serif), drawn by us so PDFKit's
/// own note fonts (a serif on the device) are never used. Kept in memory only; the downloaded file is not changed.
final class PinMarker: PDFAnnotation {
    var number = 0
    var fill: UIColor = .systemGreen

    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        let r = bounds
        UIGraphicsPushContext(context)
        context.saveGState()
        context.setFillColor(fill.cgColor)
        context.fillEllipse(in: r)
        context.setStrokeColor(UIColor.white.cgColor)
        context.setLineWidth(r.width * 0.08)
        context.strokeEllipse(in: r.insetBy(dx: r.width * 0.04, dy: r.width * 0.04))
        // A page is drawn with y up; text is drawn with y down. Flip around the marker so the number is upright.
        context.translateBy(x: 0, y: r.minY + r.maxY)
        context.scaleBy(x: 1, y: -1)
        let text = "\(number)" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: r.height * (number < 100 ? 0.5 : 0.4), weight: .bold),
            .foregroundColor: UIColor.white,
        ]
        let size = text.size(withAttributes: attrs)
        text.draw(at: CGPoint(x: r.midX - size.width / 2, y: r.midY - size.height / 2), withAttributes: attrs)
        context.restoreGState()
        UIGraphicsPopContext()
    }
}

// MARK: the pin sheet

/// One typed form a "different" pin can open.
struct PinCorrectionChoice: Identifiable {
    let title: String
    let target: EditTarget
    var id: String { title }
}

extension PinCorrectionChoice {
    /// The checklist item's own typed forms: the same ones its step card opens (StepScreen), nothing new.
    @MainActor static func choices(for action: StepTask.Action, vm: VisitViewModel) -> [PinCorrectionChoice] {
        let d = vm.draft
        let floors: [FloorID] = d.floorplan.buildings.first?.values.floorIDs ?? []
        switch action {
        case .building(let id):
            let record = id.flatMap { i in d.floorplan.buildings.first { $0.id == i } }
            return [PinCorrectionChoice(title: "Building", target: .building(record))]
        case .floor(let f, let b):
            return [PinCorrectionChoice(title: f.label, target: .floor(f, b, d.floorplan.floors.first {
                $0.id == f.rawValue && $0.values.buildingID == b   // floors share IDs between buildings
            }))]
        case .wallType: return [PinCorrectionChoice(title: "Wall type", target: .wallType(nil))]
        case .members(let types):
            var out: [PinCorrectionChoice] = []
            for m in types {
                for f in (floors.isEmpty ? [FloorID.first] : floors) {
                    out.append(PinCorrectionChoice(title: floors.count > 1 ? "\(m.label), \(f.label.lowercased())" : m.label,
                                                   target: .member(m, f, nil)))
                }
            }
            return out
        case .foundation: return [PinCorrectionChoice(title: "Foundation", target: .foundation(nil))]
        case .sheathing: return [PinCorrectionChoice(title: "Wall sheathing", target: .sheathing(nil))]
        case .hardware:
            return HardwareKind.allCases.map { k in PinCorrectionChoice(title: k.label, target: .hardware(k, nil)) }
        case .roofing: return [PinCorrectionChoice(title: "Roofing", target: .roofing(nil))]
        case .chimney: return [PinCorrectionChoice(title: "Chimney", target: .chimney(nil))]
        case .postSupport: return [PinCorrectionChoice(title: "Under a new post", target: .postSupport(nil))]
        case .groundSlope: return [PinCorrectionChoice(title: "Ground slope", target: .groundSlope(nil))]
        case .propertyLines:
            return PropertyLineSide.allCases.map { s in PinCorrectionChoice(title: s.label, target: .propertyLine(s, nil)) }
        case .nearby: return [PinCorrectionChoice(title: "Nearby structure", target: .nearby(nil))]
        case .utility(let k):
            return [PinCorrectionChoice(title: k.label, target: .utility(k, d.site.utilities.first { $0.values.kind == k }))]
        case .tapeCheck: return [PinCorrectionChoice(title: "Tape measurement", target: .measurement(.tapeCheck, nil))]
        case .openings:
            return [OpeningKind.door, .window, .opening].map { k in
                PinCorrectionChoice(title: k.label, target: .opening(k, nil, nil))
            }
        default: return []
        }
    }
}

/// Add or edit one pin. The place came from the tap and is not shown as numbers.
struct PinSheet: View {
    let vm: VisitViewModel
    @State var form: PinForm
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var picking = false
    @State private var problems: [FormProblem] = []
    @State private var correcting: EditTarget?
    @State private var before: VisitDraft?
    @State private var confirmDelete = false
    /// Photos on the pin when the sheet opened; ones taken since are offered for deletion on Cancel (as FormSheet does).
    @State private var initialPhotos: Set<String>?
    @State private var confirmDiscard = false
    /// The form as it was when the sheet opened: anything typed since is asked about on Cancel.
    @State private var startForm: PinForm?
    private var changed: Bool { startForm.map { form.hasChanges(since: $0) } ?? false }
    private var newPhotos: [String] { form.photos.filter { !(initialPhotos ?? []).contains($0) } }

    private var item: ChecklistEntry? { form.itemID.flatMap { id in vm.draft.checklist.first { $0.id == id } } }
    private var isNew: Bool { form.original == nil }
    /// Nothing chosen yet on a new pin, or the engineer asked to change it: show the list.
    private var showList: Bool { picking || (isNew && form.itemID == nil && form.status == nil && !noteOnly) }
    @State private var noteOnly = false

    var body: some View {
        NavigationStack {
            Form {
                if !problems.isEmpty {
                    Section {
                        ForEach(problems, id: \.message) { p in
                            Label(p.message, systemImage: "exclamationmark.circle.fill")
                                .foregroundStyle(Brand.error).font(.callout)
                        }
                    } header: { Text("Fix these to save") }
                }
                itemSection
                if form.itemID != nil, !showList {
                    statusSection
                    if form.status == .different { differentSection }
                    if form.status == .cantVerify {
                        Section("Why can't it be verified?") {
                            PresetButtons(options: PinForm.cantVerifyReasons, text: $form.reason)
                            TextField("Another reason", text: $form.reason, axis: .vertical).frame(minHeight: 44)
                        }
                    }
                }
                if !showList {
                    photoSection
                    Section {
                        TextField(form.itemID == nil ? "What did you see here?" : "Note (optional)", text: $form.note, axis: .vertical)
                            .frame(minHeight: 44)
                    }
                    if !isNew, !vm.isSealed {
                        Section {
                            Button("Delete pin", role: .destructive) { confirmDelete = true }.frame(minHeight: 44)
                        } footer: { Text("Its checklist item opens again, unless something else closes it.") }
                    }
                }
            }
            .disabled(vm.isSealed)
            .navigationTitle(form.original.map { "Pin \($0.number)" } ?? "New pin")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(vm.isSealed ? "Close" : "Cancel") {
                        if newPhotos.isEmpty && !changed { dismiss() } else { confirmDiscard = true }
                    }
                }
                if !vm.isSealed {
                    ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.bold().disabled(showList) }
                }
            }
            .interactiveDismissDisabled(changed || !newPhotos.isEmpty)
            .confirmationDialog(PinForm.discardTitle, isPresented: $confirmDiscard, titleVisibility: .visible) {
                if newPhotos.isEmpty {
                    Button("Discard changes", role: .destructive) { dismiss() }
                } else {
                    Button("Discard and delete \(photoCountText)", role: .destructive) {
                        for id in newPhotos { _ = vm.removeMedia(id) }
                        dismiss()
                    }
                    Button("Discard, keep \(photoCountText)") { dismiss() }
                }
                Button("Keep editing", role: .cancel) {}
            } message: {
                if newPhotos.isEmpty {
                    Text("What you entered for this pin is not saved.")
                } else {
                    Text("You took \(photoCountText) for this pin. Delete \(newPhotos.count == 1 ? "it" : "them") too?")
                }
            }
            .confirmationDialog("Delete this pin?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { delete() }
                Button("Keep it", role: .cancel) {}
            }
        }
        .cameraHost(vm)
        // The checklist item's own typed form, on top of this sheet (same pattern as WallsSheet).
        .sheet(item: $correcting, onDismiss: { tookCorrection() }) { t in FormRouter(vm: vm, target: t) }
        .onAppear {
            noteOnly = form.original != nil && form.itemID == nil
            if initialPhotos == nil { initialPhotos = Set(form.photos) }
            if startForm == nil { startForm = form }
        }
    }

    private var photoCountText: String { newPhotos.count == 1 ? "1 photo" : "\(newPhotos.count) photos" }

    // MARK: sections

    @ViewBuilder private var itemSection: some View {
        if showList {
            Section {
                TextField("Search", text: $search).frame(minHeight: 44).accessibilityIdentifier("pin-item-search")
                ForEach(DrawingPins.itemChoices(vm.draft, editing: form.original, search: search)) { c in
                    Button { pick(c.id) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.title).foregroundStyle(.primary)
                            Text([c.section, c.detail].compactMap { $0 }.joined(separator: " · "))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("pin-item-\(c.id)")
                }
                Button(DrawingPins.noteOnlyTitle) { pick(nil) }.frame(minHeight: 44)
            } header: { Text("What did you check here?") } footer: {
                Text("Open checklist items of this visit. Pick \"Note only\" for something no item asks for.")
            }
        } else {
            Section("What you checked") {
                HStack {
                    Text(item.map(StepTasks.shortTitle) ?? DrawingPins.noteOnlyTitle)
                    Spacer()
                    Button("Change") { picking = true }.buttonStyle(.borderless)
                }
                .frame(minHeight: 44)
            }
        }
    }

    private var statusSection: some View {
        Section("What did you find?") {
            ForEach(PinStatus.allCases, id: \.self) { s in
                Button { form.status = s } label: {
                    HStack(spacing: 12) {
                        Image(systemName: form.status == s ? "largecircle.fill.circle" : "circle")
                            .foregroundStyle(form.status == s ? Brand.accent : Color.secondary)
                        Text(s.label).font(.headline).foregroundStyle(Color.primary)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: Brand.fieldTapHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("pin-status-\(s.rawValue)")
                .accessibilityValue(form.status == s ? "Selected" : "")
            }
        }
    }

    @ViewBuilder private var differentSection: some View {
        let action = form.itemID.flatMap { DrawingPins.correctionAction(for: $0, in: vm.draft) }
        let choices: [PinCorrectionChoice] = action.map { PinCorrectionChoice.choices(for: $0, vm: vm) } ?? []
        Section {
            if let id = form.elementIDs.first {
                Label("Saved: \(vm.name(id))", systemImage: "checkmark.circle.fill").foregroundStyle(Brand.success)
                Button("Edit what you found") {
                    if let t = EditTarget.record(id, in: vm.draft) { correct(t) }
                }
                .frame(minHeight: 44)
            } else if choices.count == 1 {
                Button("Enter what you found") { correct(choices[0].target) }.frame(minHeight: 44)
            } else if choices.count > 1 {
                Menu {
                    ForEach(choices) { c in Button(c.title) { correct(c.target) } }
                } label: { Text("Enter what you found").frame(minHeight: 44) }
            } else {
                Text("Say what is different in the note below.").foregroundStyle(.secondary)
            }
        } header: { Text("What is there instead?") } footer: {
            if !choices.isEmpty {
                Text("This opens the usual form for this item. What you save there is the corrected value.")
            }
        }
    }

    private var photoSection: some View {
        Section("Photo") {
            TakePhotoButton(vm: vm, checklistItemIDs: form.itemID.map { [$0] } ?? []) { ids in
                for i in ids where !form.photos.contains(i) { form.photos.append(i) }
            }
            .buttonStyle(.brandSecondary)
            MediaStrip(vm: vm, photoIDs: form.photos) { removed in form.photos.removeAll { $0 == removed } }
            if form.photos.isEmpty {
                PresetButtons(options: PinForm.noPhotoReasons, text: $form.photoNullReason)
                TextField("No photo? Say why", text: $form.photoNullReason, axis: .vertical).frame(minHeight: 44)
            }
        }
    }

    // MARK: actions

    private func pick(_ itemID: String?) {
        if form.itemID != itemID {
            // Another item: what was entered for the old one does not carry over.
            form.elementIDs = []
            form.values = [:]
        }
        form.itemID = itemID
        if itemID == nil { form.status = nil }
        noteOnly = itemID == nil
        picking = false
        search = ""
    }

    private func correct(_ target: EditTarget) {
        before = vm.draft
        correcting = target
    }

    /// The typed form closed: if it saved a record, that record is this pin's corrected values.
    private func tookCorrection() {
        vm.refresh()
        if let b = before, let c = DrawingPins.correction(before: b, after: vm.draft) { form.setCorrection(c) }
        before = nil
    }

    private func save() {
        problems = vm.runProblems {
            _ = try DrawingPins.save(form, writer: vm.writer, engineerID: vm.engineerID, log: vm.deps.log)
        }
        if problems.isEmpty { dismiss() }
    }

    private func delete() {
        guard let id = form.original?.id else { return }
        problems = vm.runProblems { try DrawingPins.remove(id, writer: vm.writer, log: vm.deps.log) }
        if problems.isEmpty { dismiss() }
    }
}
