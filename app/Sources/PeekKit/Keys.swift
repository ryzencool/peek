import Foundation

/// A key of this Mac, as devices know it: by its place on a keyboard (USB),
/// or as a browser names it.
nonisolated struct Key: Equatable {
    let usage: Int?
    var name: String?
    var text: String?
    var windows: Int?

    init(code: UInt16, characters: String = "") {
        usage = Self.usages[code]
        if let (name, windows, text) = Self.named[code] {
            (self.name, self.windows, self.text) = (name, windows, text)
        } else if !characters.isEmpty, characters.unicodeScalars.allSatisfy({ $0.value >= 32 && !(0xF700...0xF8FF).contains($0.value) }) {
            name = characters
            text = characters
        }
    }

    private static let named: [UInt16: (String, Int, String?)] = [
        36: ("Enter", 13, "\r"), 76: ("Enter", 13, "\r"), 48: ("Tab", 9, nil), 51: ("Backspace", 8, nil), 53: ("Escape", 27, nil),
        117: ("Delete", 46, nil), 115: ("Home", 36, nil), 119: ("End", 35, nil), 116: ("PageUp", 33, nil), 121: ("PageDown", 34, nil),
        123: ("ArrowLeft", 37, nil), 126: ("ArrowUp", 38, nil), 124: ("ArrowRight", 39, nil), 125: ("ArrowDown", 40, nil),
        56: ("Shift", 16, nil), 60: ("Shift", 16, nil), 59: ("Control", 17, nil), 62: ("Control", 17, nil),
        58: ("Alt", 18, nil), 61: ("Alt", 18, nil), 55: ("Meta", 91, nil), 54: ("Meta", 93, nil),
    ]

    private static let usages: [UInt16: Int] = {
        var all: [UInt16: Int] = [
            36: 40, 53: 41, 51: 42, 48: 43, 49: 44, 27: 45, 24: 46, 33: 47, 30: 48, 42: 49, 41: 51, 39: 52, 50: 53, 43: 54,
            47: 55, 44: 56, 115: 74, 116: 75, 117: 76, 119: 77, 121: 78, 124: 79, 123: 80, 125: 81, 126: 82, 75: 84, 67: 85,
            78: 86, 69: 87, 76: 88, 65: 99, 10: 100, 59: 224, 56: 225, 58: 226, 55: 227, 62: 228, 60: 229, 61: 230, 54: 231,
        ]
        // A to Z, 1 to 0, and 1 to 0 beside them, in the order USB has them.
        let letters: [UInt16] = [0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16, 6]
        let digits: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25, 29], pad: [UInt16] = [83, 84, 85, 86, 87, 88, 89, 91, 92, 82]
        for (i, code) in letters.enumerated() { all[code] = 4 + i }
        for (i, code) in digits.enumerated() { all[code] = 30 + i }
        for (i, code) in pad.enumerated() { all[code] = 89 + i }
        return all
    }()
}
