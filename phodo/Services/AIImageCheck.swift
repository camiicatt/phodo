import Foundation
import ImageIO

/// "Real pics only": reads the photo's **original** file for labels that say it was
/// made by AI, before `PhotoProcessor` strips every bit of metadata.
///
/// This is the launch version of the check (see docs/AI-CHECK.md): free, on the phone,
/// a few milliseconds. It only trusts what the file says about itself, so:
/// - a label saying "AI-made" is believed (nobody fakes one just to get blocked)
/// - no label proves nothing (a screenshot drops it), so that's left alone
///
/// What counts as AI-made:
/// - Content Credentials (C2PA) or IPTC/XMP `DigitalSourceType` = `trainedAlgorithmicMedia`,
///   which is what ChatGPT/OpenAI, Midjourney, Firefly, Google and others write
/// - the prompt text Stable Diffusion tools save in PNGs (`parameters`, ComfyUI `prompt`/`workflow`)
/// - an AI tool's name in the software / creator tool fields
///
/// What doesn't: AI touch-ups on a real photo (Clean Up, Magic Eraser, generative fill),
/// labeled `compositeWithTrainedAlgorithmicMedia`. It's still your real pic.
enum AIImageCheck {
    struct Verdict: Equatable {
        /// Why it looks AI-made (for logs and tests), or nil if nothing says so.
        let reason: String?
        var isAIMade: Bool { reason != nil }
        static let clean = Verdict(reason: nil)
    }

    /// The kind message shown instead of opening the editor.
    static let message = "real pics only ☾ this one says it was made with AI"

    static func check(_ data: Data) -> Verdict {
        if let reason = rawLabel(in: data) ?? metadataLabel(in: data) { return Verdict(reason: reason) }
        return .clean
    }

    // MARK: raw bytes (Content Credentials + PNG text chunks)

    /// IPTC's code for "made entirely by a trained AI model". The composite version is
    /// spelled `compositeWithTrainedAlgorithmicMedia` (capital T), so this exact,
    /// case-sensitive string never matches a touched-up real photo.
    private static let generatedCode = Data("digitalsourcetype/trainedAlgorithmicMedia".utf8)
    /// Text chunks Stable Diffusion tools write into PNGs: chunk type + keyword.
    private static let promptChunks: [(Data, String)] = [
        ("tEXtparameters", "Stable Diffusion prompt"), ("iTXtparameters", "Stable Diffusion prompt"),
        ("tEXtprompt", "ComfyUI prompt"), ("tEXtworkflow", "ComfyUI workflow"),
    ].map { (Data($0.0.utf8), $0.1) }

    private static func rawLabel(in data: Data) -> String? {
        // C2PA manifests and XMP both carry the IPTC code as plain text, so a byte search
        // finds it in JPEG, HEIC and PNG without a C2PA library.
        if data.range(of: generatedCode) != nil { return "labeled AI-generated (Content Credentials / IPTC)" }
        if isPNG(data) {
            for (chunk, name) in promptChunks where data.range(of: chunk) != nil { return name }
        }
        return nil
    }

    private static func isPNG(_ data: Data) -> Bool {
        data.starts(with: [0x89, 0x50, 0x4E, 0x47])
    }

    // MARK: metadata fields (EXIF / TIFF / IPTC / XMP / PNG)

    /// AI tools by the name they put in Software / CreatorTool / Description fields.
    /// Lowercased; matched as substrings of those fields only, never of the whole file.
    static let toolNames = [
        "midjourney", "dall-e", "dall·e", "dalle", "chatgpt", "openai", "stable diffusion",
        "stablediffusion", "automatic1111", "comfyui", "novelai", "image playground",
        "imagen", "gemini", "ideogram", "leonardo.ai", "adobe firefly", "bing image creator",
        "microsoft designer", "nightcafe", "dreamstudio", "flux.1", "black forest labs",
        "grok imagine",
    ]

    /// Only fields that name the program that made the file. Not captions or titles,
    /// where someone might just write "my midjourney-inspired outfit".
    private static let toolFields: Set<String> = [
        "software", "creatortool", "originatingprogram", "hostcomputer", "processingsoftware",
        "generator", "make", "model",
    ]

    private static func metadataLabel(in data: Data) -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        var fields: [(key: String, value: String)] = []
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] {
            collect(props, into: &fields)
        }
        if let xmp = CGImageSourceCopyMetadataAtIndex(source, 0, nil) {
            CGImageMetadataEnumerateTagsUsingBlock(xmp, nil, [kCGImageMetadataEnumerateRecursively as String: true] as CFDictionary) { _, tag in
                let name = (CGImageMetadataTagCopyName(tag) as String?) ?? ""
                collect(CGImageMetadataTagCopyValue(tag), key: name, into: &fields)
                return true
            }
        }
        for field in fields {
            let value = field.value.lowercased()
            // the same IPTC code, when it comes as an XMP value instead of raw text
            if field.key.lowercased().contains("digitalsourcetype"),
               value.hasSuffix("/trainedalgorithmicmedia") || value == "trainedalgorithmicmedia" {
                return "labeled AI-generated (IPTC)"
            }
            guard toolFields.contains(normalized(field.key)) else { continue }
            if let tool = toolNames.first(where: { value.contains($0) }) { return "made with \(tool)" }
        }
        return nil
    }

    /// "{TIFF}.Software" / "xmp:CreatorTool" / "Software" → "software" / "creatortool".
    private static func normalized(_ key: String) -> String {
        let last = key.split(whereSeparator: { $0 == ":" || $0 == "." }).last.map(String.init) ?? key
        return last.lowercased().filter(\.isLetter)
    }

    private static func collect(_ value: Any?, key: String = "", into fields: inout [(key: String, value: String)]) {
        switch value {
        case let s as String: fields.append((key, s))
        case let dict as [String: Any]: for (k, v) in dict { collect(v, key: k, into: &fields) }
        case let array as [Any]: for v in array { collect(v, key: key, into: &fields) }
        default:
            // XMP arrays hold tags, not strings
            guard let value, CFGetTypeID(value as CFTypeRef) == CGImageMetadataTagGetTypeID() else { return }
            collect(CGImageMetadataTagCopyValue(value as! CGImageMetadataTag), key: key, into: &fields)
        }
    }
}
