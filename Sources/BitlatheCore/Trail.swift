/// The way back and forward through a window: screens, and at home the texts that were in the box.
public struct Trail: Sendable {
    public enum Place: Equatable, Sendable {
        case screen(String)
        /// Home, with this text in the box.
        case text(String)
    }

    public private(set) var back: [Place] = []
    public private(set) var forward: [Place] = []
    private static let limit = 50
    /// Each may be megabytes.
    private static let texts = 10

    public init() {}

    /// Went on from here to somewhere new, so there is nothing ahead any more.
    public mutating func left(_ place: Place) {
        forward = []
        guard back.last != place else { return }
        back.append(place)
        if case .text = place, back.count(where: \.isText) > Self.texts, let first = back.firstIndex(where: \.isText) { back.remove(at: first) }
        if back.count > Self.limit { back.removeFirst() }
    }

    /// A text came back by undoing: the step back to it would do nothing.
    public mutating func undid(to text: String) { if back.last == .text(text) { back.removeLast() } }

    /// The place before this one that can be gone to (a pipeline may have been deleted since), if there is one.
    public mutating func goBack(from here: Place, where isElsewhere: (Place) -> Bool) -> Place? { Self.step(&back, &forward, here, isElsewhere) }
    public mutating func goForward(from here: Place, where isElsewhere: (Place) -> Bool) -> Place? { Self.step(&forward, &back, here, isElsewhere) }

    private static func step(_ source: inout [Place], _ other: inout [Place], _ here: Place, _ isElsewhere: (Place) -> Bool) -> Place? {
        while let place = source.popLast() {
            guard place != here, isElsewhere(place) else { continue }
            other.append(here)
            return place
        }
        return nil
    }
}

private extension Trail.Place {
    var isText: Bool { if case .text = self { true } else { false } }
}
