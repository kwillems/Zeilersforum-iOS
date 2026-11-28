import SwiftUI
import ZeilersforumKit

#if os(iOS)
import UIKit

/// Het berichtveld. Een UITextView, omdat de opmaakknoppen de selectie en de cursor nodig hebben.
struct BBTextEditor: UIViewRepresentable {
    @Binding var value: EditorText
    /// De lettergrootte van de app (op de iPad groter, zie ReadingLayout); UIKit volgt die niet vanzelf.
    @Environment(\.dynamicTypeSize) private var typeSize

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let tv = UITextView()
        tv.font = font
        tv.backgroundColor = .clear
        tv.textContainerInset = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        tv.keyboardDismissMode = .interactive
        tv.alwaysBounceVertical = true
        tv.delegate = context.coordinator
        tv.text = value.text
        tv.selectedRange = clamp(value.selection, tv.text)
        DispatchQueue.main.async { tv.becomeFirstResponder() }
        return tv
    }

    func updateUIView(_ tv: UITextView, context: Context) {
        context.coordinator.parent = self
        if tv.font != font { tv.font = font }
        guard !context.coordinator.updating else { return }
        if tv.text != value.text {
            // Via de opmaakknoppen: als één stap ongedaan te maken.
            let all = tv.textRange(from: tv.beginningOfDocument, to: tv.endOfDocument)
            context.coordinator.updating = true
            if let all { tv.replace(all, withText: value.text) } else { tv.text = value.text }
            context.coordinator.updating = false
        }
        let sel = clamp(value.selection, tv.text)
        if tv.selectedRange != sel {
            context.coordinator.updating = true
            tv.selectedRange = sel
            tv.scrollRangeToVisible(sel)
            context.coordinator.updating = false
        }
    }

    private var font: UIFont {
        .preferredFont(forTextStyle: .body,
                       compatibleWith: UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize)))
    }

    private func clamp(_ r: NSRange, _ text: String) -> NSRange {
        let n = (text as NSString).length
        let loc = min(max(0, r.location), n)
        return NSRange(location: loc, length: min(max(0, r.length), n - loc))
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: BBTextEditor
        var updating = false
        init(_ parent: BBTextEditor) { self.parent = parent }

        private func push(_ tv: UITextView) {
            guard !updating else { return }
            let v = EditorText(tv.text, selection: tv.selectedRange)
            if v != parent.value { parent.value = v }
        }

        func textViewDidChange(_ tv: UITextView) { push(tv) }
        func textViewDidChangeSelection(_ tv: UITextView) { push(tv) }
    }
}
#else
/// Op de Mac (alleen om te controleren) een gewoon tekstveld.
struct BBTextEditor: View {
    @Binding var value: EditorText
    var body: some View {
        TextEditor(text: Binding(get: { value.text }, set: { value = EditorText($0) }))
    }
}
#endif
