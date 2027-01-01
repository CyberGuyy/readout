// Written text and spoken text are different languages. Voices trip over "/telegram:configure", "145 MB/s" or
// "1. Check main.swift", so this spells out what a person reading aloud would actually say.
// The player and the marker keep the written form; only the voice gets this one.
import FluidAudio
import Foundation

package enum Pronounce {
    private static let ordinals = ["First", "Second", "Third", "Fourth", "Fifth", "Sixth", "Seventh", "Eighth", "Ninth", "Tenth"]
    private static let units: [(String, String)] = [
        ("KB/s", "kilobytes per second"), ("MB/s", "megabytes per second"), ("GB/s", "gigabytes per second"),
        ("KB", "kilobytes"), ("MB", "megabytes"), ("GB", "gigabytes"), ("TB", "terabytes"), ("ms", "milliseconds"),
        ("secs?|s", "seconds"), ("mins?|m", "minutes"), ("hrs?|h", "hours"), ("px", "pixels"), ("kHz", "kilohertz"), ("Hz", "hertz"),
        ("fps", "frames per second"), ("k|K", "thousand"), ("M", "million"), ("bn|B", "billion"),
    ]

    package static func text(_ written: String) -> String { written.split(separator: "\n").map { line(String($0)) }.joined(separator: "\n") }

    private static func line(_ written: String) -> String {
        var s = written
        func sub(_ pattern: String, _ with: String) { s = s.replacingOccurrences(of: pattern, with: with, options: .regularExpression) }
        let letters = s.unicodeScalars.filter(\.properties.isAlphabetic)
        guard letters.filter({ $0.value > 0x24F }).count * 3 < max(1, letters.count) else { return s }   // English rules only

        // "1. Check it" is a step, not the number one.
        if let m = s.range(of: #"^\d{1,2}[.)]\s+"#, options: .regularExpression), let n = Int(s[m].prefix { $0.isNumber }) {
            s.replaceSubrange(m, with: (1...10).contains(n) ? ordinals[n - 1] + ": " : "Number \(n): ")
        }
        // Shorthand
        sub(#"\b[Ee]\.g\.,?"#, "for example,"); sub(#"\b[Ii]\.e\.,?"#, "that is,"); sub(#"\bvs\.?(?=\s)"#, "versus")
        sub(#"\bw/o\b"#, "without"); sub(#"\bw/(?=\s|\w)"#, "with "); sub(#"\betc\.?(?=\s|$|[,;)])"#, "et cetera"); sub(#"\bapprox\.?(?=\s)"#, "approximately")
        // Sizes and times, before "/" is spelled out. "1990s" is a decade, not a length of time.
        sub(#"\b24/7\b"#, "twenty four seven")
        sub(#"(?<=\d)/mo\b"#, "/month"); sub(#"(?<=\d)/yr\b"#, "/year"); sub(#"(?<=\d)/(?=[a-z]{3,})"#, " per ")
        sub(#"\$(\d[\d,.]*)\s?[Mm]\b"#, "$1 million dollars"); sub(#"\$(\d[\d,.]*)\s?[Kk]\b"#, "$1 thousand dollars")
        for (u, name) in units { sub(#"(?<=\d)(?<!\b\d{4})\s?(?:"# + u + #")(?![A-Za-z0-9/'’])"#, " " + name) }
        // Commands, flags, files and code names
        sub(#"(?<=[a-z]{2})([.!?])(?=[A-Z][a-z])"#, "$1 ")
        sub(#"(?<=^|[\s("'])/([A-Za-z][\w\-]*):([\w\-]+)"#, "slash $1 $2")
        sub(#"(?<=^|[\s("'])/(?=[A-Za-z])"#, "slash ")
        sub(#"(?<=^|\s)--?(?=[A-Za-z])"#, "")
        sub(#"(?<=^|[\s("'])\.(?=[A-Za-z]{2,})"#, "dot ")
        sub(#"(?<=[A-Za-z0-9)][A-Za-z0-9_\-])\.(?=[a-z][a-z0-9]{0,9}\b)|(?<=\b[a-z])\.(?=[a-z]{2,9}\b)"#, " dot ")
        s = s.components(separatedBy: " ").map(splitCodeName).joined(separator: " ")
        sub(#"(?<=[A-Za-z])/(?=[A-Za-z])"#, " slash "); sub(#"\s/\s"#, " or ")
        // Versions, sizes and signs
        sub(#"\bv(?=\d)"#, "version ")
        while let r = s.range(of: #"\b\d+(?:\.\d+){2,}\b"#, options: .regularExpression) { s.replaceSubrange(r, with: s[r].replacingOccurrences(of: ".", with: " point ")) }
        sub(#"(?<=[A-Za-z])-(?=\d)|(?<=\d)-(?=[A-Z])"#, " ")
        sub(#"\b1 (\w+?)s\b(?= |$|[.,;:])(?<=bytes|seconds|minutes|hours|pixels)"#, "1 $1")
        sub(#"\s&\s"#, " and "); sub(#"(?<=\s)\+(?=\s)"#, "plus"); sub(#"(?<=\s)=(?=\s)"#, "equals"); sub(#"(?<=\s|^)#(?=\d)"#, "number ")
        sub(#"(?<=\s|^|\()\+(?=\d)"#, "plus "); sub(#"≥\s?"#, "at least "); sub(#"≤\s?"#, "at most "); sub(#"≈\s?"#, "about ")
        sub(#"\s[·•]\s"#, ", "); sub(#"["“”]"#, "")
        s = TextNormalizer.shared.tnNormalizeSentence(s)
        sub(#" {2,}"#, " ")
        return s.trimmed.isEmpty ? written : s.trimmed
    }

    /// "Ишка" becomes "Ishka", for a voice that only knows English letters and makes noises at any others.
    package static func latin(_ text: String) -> String {
        text.components(separatedBy: " ").map { word in
            guard word.unicodeScalars.contains(where: { $0.properties.isAlphabetic && $0.value > 0x24F }) else { return word }
            let said = word.applyingTransform(StringTransform("Russian-Latin/BGN"), reverse: false) ?? word
            let plain = (said.applyingTransform(.toLatin, reverse: false) ?? said).applyingTransform(.stripDiacritics, reverse: false) ?? said
            return plain.replacingOccurrences(of: #"[ʹʺ·]"#, with: "", options: .regularExpression)
        }.joined(separator: " ")
    }

    /// "AXIsProcessTrusted" becomes "AX Is Process Trusted"; names like GitHub, macOS and iPhone are left alone.
    private static func splitCodeName(_ word: String) -> String {
        let humps = word.replacingOccurrences(of: #"(?<=[a-z0-9])(?=[A-Z])|(?<=[A-Z])(?=[A-Z][a-z])"#, with: " ", options: .regularExpression)
        let parts = humps.split(separator: " ")
        let camel = word.first?.isLowercase == true && word.range(of: #"^(i|e|mac|tv|watch|x)[A-Z]"#, options: .regularExpression) == nil
        return parts.count > 2 || (camel && parts.count == 2) ? humps : word
    }
}
