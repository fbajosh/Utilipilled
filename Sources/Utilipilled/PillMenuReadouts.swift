import AppKit

/// Keep the readout inside the title column so AppKit can lay out the chevron
/// in its own column. A native menu badge and chevron share trailing space.
final class PillMenuReadouts {
    private struct Row: Equatable {
        let title: String
        let readout: String
        let isShortcut: Bool
    }

    private let titleFont = NSFont.menuFont(ofSize: 0)
    private let badgeFont = NSFont.systemFont(ofSize: 11, weight: .semibold)
    private var rows: [NSMenuItem: Row] = [:]

    func update(_ readout: String?, title: String, for entry: NSMenuItem, isShortcut: Bool = false) {
        let row = readout.map { Row(title: title, readout: $0, isShortcut: isShortcut) }
        if row == nil {
            entry.attributedTitle = nil
            entry.title = title
            entry.setAccessibilityLabel(title)
        }
        guard rows[entry] != row else { return }
        rows[entry] = row
        layout()
    }

    func layout() {
        let gap: CGFloat = 12
        let titleAttributes: [NSAttributedString.Key: Any] = [.font: titleFont]
        let badgeAttributes: [NSAttributedString.Key: Any] = [.font: badgeFont, .foregroundColor: NSColor.labelColor]
        let shortcutAttributes: [NSAttributedString.Key: Any] = [.font: titleFont, .foregroundColor: NSColor.secondaryLabelColor]
        let visibleRows = rows.filter { !$0.key.isHidden }
        let widths = visibleRows.mapValues { row in
            let titleWidth = (row.title as NSString).size(withAttributes: titleAttributes).width
            let attributes = row.isShortcut ? shortcutAttributes : badgeAttributes
            let textWidth = (row.readout as NSString).size(withAttributes: attributes).width
            return (title: titleWidth, readout: ceil(textWidth) + (row.isShortcut ? 0 : 16))
        }
        let columnWidth = widths.values.map { ceil($0.title + gap + $0.readout) }.max() ?? 0

        for (entry, row) in visibleRows {
            guard let width = widths[entry] else { continue }
            let trailingImage = NSImage(size: NSSize(width: width.readout, height: 16), flipped: false) { rect in
                let attributes = row.isShortcut ? shortcutAttributes : badgeAttributes
                if !row.isShortcut {
                    NSColor.labelColor.withAlphaComponent(0.14).setFill()
                    NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2).fill()
                }
                let text = row.readout as NSString
                let textSize = text.size(withAttributes: attributes)
                text.draw(at: NSPoint(x: (rect.width - textSize.width) / 2,
                                      y: (rect.height - textSize.height) / 2),
                          withAttributes: attributes)
                return true
            }

            let title = NSMutableAttributedString(string: row.title, attributes: titleAttributes)
            let spacer = NSTextAttachment()
            let spacerWidth = columnWidth - width.title - width.readout
            spacer.image = NSImage(size: NSSize(width: spacerWidth, height: 1))
            spacer.bounds = NSRect(x: 0, y: 0, width: spacerWidth, height: 1)
            title.append(NSAttributedString(attachment: spacer))

            let attachment = NSTextAttachment()
            attachment.attachmentCell = TrailingTextCell(imageCell: trailingImage)
            title.append(NSAttributedString(attachment: attachment))
            entry.title = row.title
            entry.attributedTitle = title
            entry.setAccessibilityLabel(row.title + ", " + row.readout)
        }
    }
}


private final class TrailingTextCell: NSTextAttachmentCell {
    // Recent AppKit menus reserve extra width after the measured title.
    // Use that space to tuck the badge in next to the native chevron.
    private var trailingOffset: CGFloat {
        if #available(macOS 26.0, *) { return 14 }
        return 0
    }

    override func cellBaselineOffset() -> NSPoint { NSPoint(x: 0, y: -3) }

    override func draw(withFrame frame: NSRect, in view: NSView?) {
        image?.draw(in: frame.offsetBy(dx: trailingOffset, dy: 0))
    }

    override func draw(withFrame frame: NSRect, in view: NSView?, characterIndex: Int) {
        draw(withFrame: frame, in: view)
    }

    override func draw(withFrame frame: NSRect, in view: NSView?, characterIndex: Int, layoutManager: NSLayoutManager) {
        draw(withFrame: frame, in: view)
    }
}
