import Foundation

/// RFC 4180 comma-separated values.
///
/// Hand-written rather than taken from a dependency, because the whole package has no
/// runtime dependencies and this is forty lines. The reader exists only so the writer can
/// be tested properly: checking a writer by comparing it against a string you also wrote
/// tests your typing, whereas a round trip through an independent parser tests the
/// escaping.
public enum CSV {

    /// Quotes a field if it needs quoting, and doubles any quotes inside it.
    ///
    /// Three characters force quoting, and all three occur in this app's data: a comma in
    /// a note, a newline in a note typed on a phone keyboard, and a double quote in a
    /// lithology description like `"andesite" of the old survey`. Getting this wrong does
    /// not fail loudly — it shifts every later column of that one row, which is the kind
    /// of corruption found months later in a spreadsheet.
    /// Tested over scalars, not characters. `"\r\n"` is a **single** `Character` in Swift
    /// — one extended grapheme cluster — so `field.contains("\r")` is false for a field
    /// containing a Windows line ending, and the field goes out unquoted with a raw CRLF
    /// inside it, splitting one row into two. The round-trip test is what found this.
    public static func escape(_ field: String) -> String {
        let needsQuoting = field.unicodeScalars.contains { scalar in
            scalar == "," || scalar == "\"" || scalar == "\n" || scalar == "\r"
        }
        guard needsQuoting else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    public static func row(_ fields: [String]) -> String {
        fields.map(escape).joined(separator: ",")
    }

    /// A whole document, with CRLF line endings as the standard specifies.
    ///
    /// - Parameter byteOrderMark: prepends a UTF-8 BOM. Excel on Windows reads a BOM-less
    ///   UTF-8 file as the system code page, which turns every Chinese character in a
    ///   lithology note or a station name into mojibake. The BOM costs three bytes and is
    ///   ignored by every tool that matters, so it defaults to on — but it is a flag
    ///   because a BOM is unwelcome in a file destined for a script.
    public static func document(
        header: [String],
        rows: [[String]],
        byteOrderMark: Bool = true
    ) -> String {
        let lines = ([header] + rows).map(row)
        let body = lines.joined(separator: "\r\n") + "\r\n"
        return byteOrderMark ? "\u{FEFF}" + body : body
    }

    /// Parses a document back into rows. Tolerant of LF-only input and a leading BOM.
    ///
    /// Only as complete as the round-trip tests need, which is to say: quoted fields,
    /// doubled quotes, and embedded commas and newlines.
    public static func parse(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var fields: [String] = []
        var field = String.UnicodeScalarView()
        var inQuotes = false
        var iterator = text.unicodeScalars.makeIterator()
        var pending: Unicode.Scalar?
        var atStart = true

        func endField() {
            fields.append(String(field))
            field = String.UnicodeScalarView()
        }
        func endRow() {
            endField()
            rows.append(fields)
            fields = []
        }

        while let scalar = pending ?? iterator.next() {
            pending = nil

            if atStart {
                atStart = false
                // A leading BOM belongs to the file, not to the first column's name.
                if scalar == "\u{FEFF}" { continue }
            }

            if inQuotes {
                if scalar == "\"" {
                    // A quote inside a quoted field is either an escaped quote or the end
                    // of the field; only the next scalar says which.
                    if let next = iterator.next() {
                        if next == "\"" {
                            field.append("\"")
                        } else {
                            inQuotes = false
                            pending = next
                        }
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.append(scalar)
                }
                continue
            }

            switch scalar {
            case "\"" where field.isEmpty:
                inQuotes = true
            case ",":
                endField()
            case "\r":
                // CRLF or a lone CR both end the row.
                if let next = iterator.next(), next != "\n" { pending = next }
                endRow()
            case "\n":
                endRow()
            default:
                field.append(scalar)
            }
        }

        // A trailing newline leaves nothing pending; anything else is a final row.
        if !field.isEmpty || !fields.isEmpty { endRow() }
        return rows
    }
}
