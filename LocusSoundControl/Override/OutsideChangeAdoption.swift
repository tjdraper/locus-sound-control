import Foundation

/// Decides whether the output landing somewhere the app did not put it was someone's deliberate
/// choice, to be adopted as the override, or macOS falling back on its own.
///
/// CoreAudio reports a change to the default output the same way whoever made it, so the only
/// thing to go on is the resulting device. Comparing against what the app expects, rather than
/// counting its own writes, means a missed or doubled notification cannot put the two out of step.
nonisolated enum OutsideChangeAdoption {
    enum Decision: Equatable {
        /// The output is where the app expects it, or somewhere it cannot act on.
        case nothingToAdopt

        case adopt(Reason)

        /// Close enough behind a device list change to be macOS's own pick, so priority decides.
        case leaveToPriority

        /// An override ends only when it is cancelled or its device leaves. macOS routing to AirPods
        /// on its own reports exactly like a choice made in Control Center, so adopting either
        /// would let the AirPods take over.
        case holdOverride
    }

    enum Reason: Equatable {
        case outsideChange

        /// macOS switches to a device the moment it connects. Adopting that is what lets a device
        /// nobody has placed in the order play at all, since a queued device is never chosen
        /// automatically. It holds each time the device returns until it is placed, not only the
        /// first time, so a device behaves the same until the user decides where it goes.
        case newDevice
    }

    /// macOS picks a fallback when a device leaves, and follows a device that arrives, and some of
    /// those picks land after the list has held still. Too long and a real choice made right after
    /// plugging something in gets reverted.
    static let settleGrace = Duration.seconds(3)

    /// - Parameters:
    ///   - current: The output, if it is one of the connected devices. One that is not, or is not
    ///     listed yet, is nothing an override could hold on to.
    ///   - expectedUID: What the app last wrote, or what it last chose to leave alone. Nil until it
    ///     has done either, so the output found at launch is never mistaken for a choice.
    ///   - sinceSettle: How long ago the device list last settled, or nil if it has not since launch.
    static func decide(
        current: AudioOutputDevice?,
        expectedUID: String?,
        overrideUID: String?,
        order: PriorityOrder,
        sinceSettle: Duration?
    ) -> Decision {
        guard let current, let expectedUID, current.uid != expectedUID, current.uid != overrideUID
        else { return .nothingToAdopt }

        if overrideUID != nil { return .holdOverride }
        if order.entry(forUID: current.uid)?.isQueued != false { return .adopt(.newDevice) }
        if let sinceSettle, sinceSettle < settleGrace { return .leaveToPriority }
        return .adopt(.outsideChange)
    }
}
