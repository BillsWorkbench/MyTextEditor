import AppKit
@MainActor final class Gutter:NSView {
    weak var editor:Editor?
    override var isFlipped:Bool {true}
    override func draw(_ rect:NSRect){
        NSColor.controlBackgroundColor.setFill()
        rect.fill()
        guard let e=editor,let lm=e.layoutManager,let tc=e.textContainer else{return}
        let visible=e.visibleRect
        let offset=e.textContainerOrigin.y
        let glyphs=lm.glyphRange(forBoundingRect:visible.offsetBy(dx:-e.textContainerOrigin.x,dy:-offset),in:tc)
        let chars=lm.characterRange(forGlyphRange:glyphs,actualGlyphRange:nil)
        let attrs:[NSAttributedString.Key:Any]=[.font:NSFont.monospacedDigitSystemFont(ofSize:12,weight:.medium),.foregroundColor:NSColor.secondaryLabelColor]
        for i in e.row(chars.location)..<e.starts.count {
            let pos=e.starts[i]
            if pos>chars.upperBound || pos>e.textStorage!.length {break}
            let line=pos==e.textStorage!.length ? lm.extraLineFragmentRect:lm.lineFragmentRect(forGlyphAt:lm.glyphIndexForCharacter(at:pos),effectiveRange:nil)
            let number=String(i+1) as NSString
            let size=number.size(withAttributes:attrs)
            number.draw(at:NSPoint(x:bounds.width-size.width-8,y:offset+line.midY-visible.minY-size.height/2),withAttributes:attrs)
        }
    }
}
