import AppKit
import SwiftUI

/// SwiftUI allocates the alignment rectangle of an NSViewRepresentable. The
/// rounded AppKit button otherwise extends beyond that rectangle, including
/// outside a ScrollView's clip view. Use the actual control bounds for layout.
@MainActor private final class NativeActionButton: NSButton {
    override var alignmentRectInsets: NSEdgeInsets {NSEdgeInsets(top:0,left:0,bottom:0,right:0)}
}

/// Native controls expose identifiers for in-window interaction checks without
/// global Accessibility/event-injection permission or a second command path.
package struct NativeAction: NSViewRepresentable {
    package let title: String; package let id: String; package var enabled = true
    package var key: String = ""; package let action: @MainActor () -> Void
    package var plain = false
    package init(_ title: String,id: String,enabled: Bool = true,key: String = "",plain: Bool = false,action: @escaping @MainActor () -> Void) {
        self.title=title;self.id=id;self.enabled=enabled;self.key=key;self.plain=plain;self.action=action
    }
    package func makeCoordinator() -> Coordinator { Coordinator(action) }
    package func makeNSView(context: Context) -> NSButton {
        let b=NativeActionButton(title:title,target:context.coordinator,action:#selector(Coordinator.invoke))
        b.bezelStyle = .rounded;b.controlSize = .regular
        b.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        return b
    }
    package func sizeThatFits(_ proposal: ProposedViewSize,nsView: NSButton,context: Context) -> CGSize? {
        let intrinsic=nsView.intrinsicContentSize
        return CGSize(width:proposal.width.flatMap{$0.isFinite ? $0:nil} ?? intrinsic.width,
                      height:proposal.height.flatMap{$0.isFinite ? $0:nil} ?? intrinsic.height)
    }
    package func updateNSView(_ b: NSButton,context: Context) {
        b.title=title;b.identifier = .init(id);b.setAccessibilityIdentifier(id);b.isEnabled=enabled && context.environment.isEnabled
        b.isBordered = !plain;b.alignment = plain ? .left:.center
        b.font = .systemFont(ofSize:13);b.cell?.lineBreakMode = .byTruncatingMiddle
        b.keyEquivalent=key;b.keyEquivalentModifierMask = .command
        context.coordinator.action=action
    }
    @MainActor package final class Coordinator: NSObject {
        var action: @MainActor () -> Void
        init(_ action: @escaping @MainActor () -> Void){self.action=action}
        @objc func invoke(){action()}
    }
}
package struct NativeChoice: NSViewRepresentable {
    package struct Option {package let id: String;package let title: String;package init(_ id: String,_ title: String){self.id=id;self.title=title}}
    @Binding package var value: String
    package let id: String;package let options: [Option]
    package init(value: Binding<String>,id: String,options: [Option]){self._value=value;self.id=id;self.options=options}
    package func makeCoordinator() -> Coordinator {Coordinator(self)}
    package func makeNSView(context: Context) -> NSPopUpButton {
        let v=NSPopUpButton(frame:.zero,pullsDown:false);v.target=context.coordinator;v.action=#selector(Coordinator.select)
        v.setContentCompressionResistancePriority(.defaultLow,for:.horizontal);v.cell?.lineBreakMode = .byTruncatingMiddle
        return v
    }
    package func sizeThatFits(_ proposal: ProposedViewSize,nsView: NSPopUpButton,context: Context) -> CGSize? {
        let intrinsic=nsView.intrinsicContentSize
        return CGSize(width:proposal.width.flatMap{$0.isFinite ? $0:nil} ?? intrinsic.width,
                      height:proposal.height.flatMap{$0.isFinite ? $0:nil} ?? intrinsic.height)
    }
    package func updateNSView(_ v: NSPopUpButton,context: Context) {
        context.coordinator.parent=self
        v.isEnabled=context.environment.isEnabled
        if v.itemArray.map({($0.representedObject as? String).map{Data($0.utf8)}}) != options.map({Optional(Data($0.id.utf8))}) || v.itemTitles.map({Data($0.utf8)}) != options.map({Data($0.title.utf8)}) {
            v.removeAllItems()
            let menu=NSMenu();menu.autoenablesItems=false
            for option in options{let item=NSMenuItem(title:option.title,action:nil,keyEquivalent:"");item.representedObject=option.id;menu.addItem(item)}
            v.menu=menu
        }
        if let i=options.firstIndex(where:{Data($0.id.utf8)==Data(value.utf8)}) {v.selectItem(at:i)}else{v.selectItem(at:0)}
        v.identifier = .init(id);v.setAccessibilityIdentifier(id)
    }
    @MainActor package final class Coordinator: NSObject {
        var parent: NativeChoice;init(_ p: NativeChoice){parent=p}
        @objc func select(_ sender: NSPopUpButton){parent.value=sender.selectedItem?.representedObject as? String ?? ""}
    }
}
package struct NativeTextInput: NSViewRepresentable {
    @Binding package var text: String; package let id: String; package var placeholder: String = ""
    package var secure = false; package var onSubmit: @MainActor () -> Void = {}
    private var resetGeneration:UInt64?
    package init(text:Binding<String>,id:String,placeholder:String = "",secure:Bool = false,onSubmit:@escaping @MainActor ()->Void = {}){self._text=text;self.id=id;self.placeholder=placeholder;self.secure=secure;self.onSubmit=onSubmit}
    /// Opt in to discarding this control's active edit on an explicit model reset.
    package func resetEditing(on generation:UInt64)->Self {var input=self;input.resetGeneration=generation;return input}
    package func makeCoordinator() -> Coordinator { Coordinator(self) }
    package func makeNSView(context: Context) -> NSTextField {
        let f=secure ? NSSecureTextField() : NSTextField()
        f.isEditable=true;f.isSelectable=true;f.isBezeled=true;f.bezelStyle = .roundedBezel
        f.delegate=context.coordinator;f.target=context.coordinator;f.action=#selector(Coordinator.submit)
        f.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        f.font = .systemFont(ofSize:13);return f
    }
    package func sizeThatFits(_ proposal: ProposedViewSize,nsView: NSTextField,context: Context) -> CGSize? {
        let intrinsic=nsView.intrinsicContentSize
        return CGSize(width:proposal.width.flatMap{$0.isFinite ? $0:nil} ?? intrinsic.width,
                      height:proposal.height.flatMap{$0.isFinite ? $0:nil} ?? intrinsic.height)
    }
    package func updateNSView(_ f: NSTextField,context: Context) {
        context.coordinator.parent=self
        f.isEnabled=context.environment.isEnabled;f.isEditable=context.environment.isEnabled
        if let generation=resetGeneration,generation != context.coordinator.processedResetGeneration {
            context.coordinator.isResetting=true
            defer{context.coordinator.isResetting=false}
            _=f.abortEditing()
            f.stringValue=text
            context.coordinator.processedResetGeneration=generation
        }else if Data(f.stringValue.utf8) != Data(text.utf8), f.currentEditor()==nil {f.stringValue=text}
        f.identifier = .init(id);f.setAccessibilityIdentifier(id);f.placeholderString=placeholder
    }
    @MainActor package final class Coordinator: NSObject,NSTextFieldDelegate {
        var parent: NativeTextInput
        var processedResetGeneration:UInt64?
        var isResetting=false
        init(_ p: NativeTextInput){parent=p;processedResetGeneration=p.resetGeneration}
        package func controlTextDidChange(_ obj: Notification) {
            guard !isResetting else{return}
            if let f=obj.object as? NSTextField {parent.text=f.stringValue}
        }
        @objc func submit(){parent.onSubmit()}
    }
}
