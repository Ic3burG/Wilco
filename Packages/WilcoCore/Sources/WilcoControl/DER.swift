import Foundation

/// A small DER (ASN.1 Distinguished Encoding Rules) encoder: only the types an
/// X.509 v3 certificate needs. Every function returns one complete element
/// (tag, length, content).
enum DER {
    // MARK: Tags

    static let booleanTag: UInt8 = 0x01
    static let integerTag: UInt8 = 0x02
    static let bitStringTag: UInt8 = 0x03
    static let octetStringTag: UInt8 = 0x04
    static let oidTag: UInt8 = 0x06
    static let utf8StringTag: UInt8 = 0x0C
    static let printableStringTag: UInt8 = 0x13
    static let utcTimeTag: UInt8 = 0x17
    static let generalizedTimeTag: UInt8 = 0x18
    static let sequenceTag: UInt8 = 0x30
    static let setTag: UInt8 = 0x31

    // MARK: Building blocks

    /// The length octets: short form below 128, long form above.
    static func length(_ count: Int) -> Data {
        if count < 0x80 { return Data([UInt8(count)]) }
        var bytes: [UInt8] = []
        var rest = count
        while rest > 0 {
            bytes.insert(UInt8(rest & 0xFF), at: 0)
            rest >>= 8
        }
        return Data([0x80 | UInt8(bytes.count)] + bytes)
    }

    static func element(tag: UInt8, _ content: Data) -> Data {
        Data([tag]) + length(content.count) + content
    }

    // MARK: Constructed types

    static func sequence(_ parts: [Data]) -> Data {
        element(tag: sequenceTag, parts.reduce(Data(), +))
    }

    /// A SET OF: DER orders the encoded members by their bytes.
    static func set(_ parts: [Data]) -> Data {
        let sorted = parts.sorted { $0.lexicographicallyPrecedes($1) }
        return element(tag: setTag, sorted.reduce(Data(), +))
    }

    /// A context-specific tag such as `[0]` or `[3]`. `constructed` is true for
    /// EXPLICIT tagging (the content is a whole element) and false for an
    /// IMPLICIT primitive such as a subjectAltName dNSName.
    static func contextSpecific(tag: UInt, constructed: Bool, _ content: Data) -> Data {
        let classBits: UInt8 = 0x80 | (constructed ? 0x20 : 0)
        if tag < 31 { return element(tag: classBits | UInt8(tag), content) }
        // High tag number form: 0x1F, then the number in base 128.
        return Data([classBits | 0x1F]) + base128(tag) + length(content.count) + content
    }

    // MARK: Primitive types

    static func boolean(_ value: Bool) -> Data {
        element(tag: booleanTag, Data([value ? 0xFF : 0x00]))
    }

    /// A non-negative INTEGER from big-endian bytes. Leading zeros are
    /// dropped and a zero is put back in front when the top bit is set, so
    /// the value stays positive. No bytes encodes zero.
    static func integer(_ bigEndian: Data) -> Data {
        var bytes = Array(bigEndian.drop { $0 == 0 })
        if bytes.isEmpty { bytes = [0] }
        if bytes[0] & 0x80 != 0 { bytes.insert(0, at: 0) }
        return element(tag: integerTag, Data(bytes))
    }

    static func integer(_ value: UInt) -> Data {
        var bytes: [UInt8] = []
        var rest = value
        repeat {
            bytes.insert(UInt8(rest & 0xFF), at: 0)
            rest >>= 8
        } while rest > 0
        return integer(Data(bytes))
    }

    /// A BIT STRING whose last byte has `unusedBits` padding bits (0–7).
    static func bitString(_ bytes: Data, unusedBits: UInt8 = 0) -> Data {
        element(tag: bitStringTag, Data([unusedBits & 0x07]) + bytes)
    }

    static func octetString(_ bytes: Data) -> Data {
        element(tag: octetStringTag, bytes)
    }

    /// An OBJECT IDENTIFIER from its arcs, such as `[2, 5, 29, 17]`. Needs at
    /// least two arcs; the first is 0, 1 or 2.
    static func oid(_ arcs: [UInt]) -> Data {
        guard arcs.count >= 2 else { return element(tag: oidTag, Data()) }
        var content = base128(arcs[0] * 40 + arcs[1])
        for arc in arcs.dropFirst(2) { content += base128(arc) }
        return element(tag: oidTag, content)
    }

    static func utf8String(_ text: String) -> Data {
        element(tag: utf8StringTag, Data(text.utf8))
    }

    static func printableString(_ text: String) -> Data {
        element(tag: printableStringTag, Data(text.utf8))
    }

    /// `YYMMDDHHMMSSZ` in UTC. RFC 5280 uses it for years 1950–2049.
    static func utcTime(_ date: Date) -> Data {
        let parts = utcParts(date)
        let text = twoDigits(parts.year % 100) + parts.rest
        return element(tag: utcTimeTag, Data(text.utf8))
    }

    /// `YYYYMMDDHHMMSSZ` in UTC, for years outside 1950–2049.
    static func generalizedTime(_ date: Date) -> Data {
        let parts = utcParts(date)
        let year = String(parts.year)
        let text = String(repeating: "0", count: max(0, 4 - year.count)) + year + parts.rest
        return element(tag: generalizedTimeTag, Data(text.utf8))
    }

    /// UTCTime or GeneralizedTime, whichever RFC 5280 asks for at that date.
    static func time(_ date: Date) -> Data {
        (1950...2049).contains(utcYear(date)) ? utcTime(date) : generalizedTime(date)
    }

    static func utcYear(_ date: Date) -> Int {
        utcCalendar.component(.year, from: date)
    }

    // MARK: Helpers

    private static let utcCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    /// The year, and the month to second plus `Z`. Fractions of a second are dropped.
    private static func utcParts(_ date: Date) -> (year: Int, rest: String) {
        let c = utcCalendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let rest = [c.month, c.day, c.hour, c.minute, c.second].map { twoDigits($0 ?? 0) }.joined() + "Z"
        return (c.year ?? 0, rest)
    }

    private static func twoDigits(_ value: Int) -> String {
        value < 10 ? "0\(value)" : String(value)
    }

    /// Base 128, most significant group first, high bit set on all but the last.
    private static func base128(_ value: UInt) -> Data {
        var bytes: [UInt8] = [UInt8(value & 0x7F)]
        var rest = value >> 7
        while rest > 0 {
            bytes.insert(UInt8(rest & 0x7F) | 0x80, at: 0)
            rest >>= 7
        }
        return Data(bytes)
    }
}
