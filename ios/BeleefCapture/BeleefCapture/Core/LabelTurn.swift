import Foundation

/// When a room's name is printed on its side, as plans do for a long narrow galley kitchen.
public enum LabelTurn {
    /// True when the room is at least 1.8 times taller than wide on the page, the text does not fit
    /// across it at this size, but does fit turned a quarter turn.
    public static func turnsOnItsSide(roomWidth: Double, roomHeight: Double, textWidth: Double, textHeight: Double,
                                      margin: Double) -> Bool {
        guard roomWidth > 0, roomHeight >= roomWidth * 1.8 else { return false }
        let fitsAcross = textWidth + 2 * margin <= roomWidth
        let fitsTurned = textHeight + 2 * margin <= roomWidth && textWidth + 2 * margin <= roomHeight
        return !fitsAcross && fitsTurned
    }
}
