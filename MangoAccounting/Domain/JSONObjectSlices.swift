// JSONObjectSlices.swift
//
// Splits a stored JSON object into its members without decoding their values,
// and joins members back into an object. A store that keeps one JSON object
// with an entry per year can then decode each entry on its own, and write an
// entry it cannot decode back exactly as it was read.

import Foundation

enum JSONObjectSlices {

    /// The members of the JSON object in `data`, in stored order, each value
    /// as its raw bytes. Nil when `data` is not a single well-formed JSON
    /// object. A value is not checked beyond its brackets and quotes; the
    /// caller decodes it.
    static func members(of data: Data) -> [(key: String, value: Data)]? {
        let bytes = [UInt8](data)
        var index = 0
        var members: [(key: String, value: Data)] = []

        func skipWhitespace() {
            while index < bytes.count, isWhitespace(bytes[index]) { index += 1 }
        }

        skipWhitespace()
        guard index < bytes.count, bytes[index] == UInt8(ascii: "{") else { return nil }
        index += 1
        skipWhitespace()
        if index < bytes.count, bytes[index] == UInt8(ascii: "}") {
            index += 1
            skipWhitespace()
            return index == bytes.count ? [] : nil
        }

        while true {
            skipWhitespace()
            guard index < bytes.count, bytes[index] == UInt8(ascii: "\""),
                  let keyEnd = endOfString(bytes, from: index),
                  let key = try? JSONSerialization.jsonObject(
                      with: Data(bytes[index..<keyEnd]), options: .fragmentsAllowed
                  ) as? String
            else { return nil }
            index = keyEnd
            skipWhitespace()
            guard index < bytes.count, bytes[index] == UInt8(ascii: ":") else { return nil }
            index += 1
            skipWhitespace()
            guard let valueEnd = endOfValue(bytes, from: index) else { return nil }
            members.append((key, Data(bytes[index..<valueEnd])))
            index = valueEnd
            skipWhitespace()
            guard index < bytes.count else { return nil }
            if bytes[index] == UInt8(ascii: ",") {
                index += 1
                continue
            }
            guard bytes[index] == UInt8(ascii: "}") else { return nil }
            index += 1
            skipWhitespace()
            return index == bytes.count ? members : nil
        }
    }

    /// A JSON object of `members`: keys sorted as `JSONEncoder` sorts them
    /// with `.sortedKeys`, each value inserted byte for byte.
    static func object(_ members: [String: Data]) -> Data? {
        var result = Data("{".utf8)
        for (position, key) in members.keys.sorted().enumerated() {
            guard let encodedKey = try? JSONEncoder().encode(key), let value = members[key] else { return nil }
            if position > 0 { result.append(UInt8(ascii: ",")) }
            result.append(encodedKey)
            result.append(UInt8(ascii: ":"))
            result.append(value)
        }
        result.append(UInt8(ascii: "}"))
        return result
    }

    private static func isWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D
    }

    /// The index just past the string that starts with the quote at `start`.
    private static func endOfString(_ bytes: [UInt8], from start: Int) -> Int? {
        var index = start + 1
        while index < bytes.count {
            switch bytes[index] {
            case UInt8(ascii: "\\"): index += 2
            case UInt8(ascii: "\""): return index + 1
            default: index += 1
            }
        }
        return nil
    }

    /// The index just past the value that starts at `start`: a string, an
    /// object or array (brackets balanced, strings skipped), or a number or
    /// literal (up to the next separator).
    private static func endOfValue(_ bytes: [UInt8], from start: Int) -> Int? {
        guard start < bytes.count else { return nil }
        switch bytes[start] {
        case UInt8(ascii: "\""):
            return endOfString(bytes, from: start)
        case UInt8(ascii: "{"), UInt8(ascii: "["):
            var closers: [UInt8] = []
            var index = start
            while index < bytes.count {
                switch bytes[index] {
                case UInt8(ascii: "\""):
                    guard let end = endOfString(bytes, from: index) else { return nil }
                    index = end
                    continue
                case UInt8(ascii: "{"):
                    closers.append(UInt8(ascii: "}"))
                case UInt8(ascii: "["):
                    closers.append(UInt8(ascii: "]"))
                case UInt8(ascii: "}"), UInt8(ascii: "]"):
                    guard closers.last == bytes[index] else { return nil }
                    closers.removeLast()
                    if closers.isEmpty { return index + 1 }
                default:
                    break
                }
                index += 1
            }
            return nil
        default:
            var index = start
            while index < bytes.count, !isWhitespace(bytes[index]),
                  ![UInt8(ascii: ","), UInt8(ascii: "}"), UInt8(ascii: "]")].contains(bytes[index]) {
                index += 1
            }
            return index > start ? index : nil
        }
    }
}
