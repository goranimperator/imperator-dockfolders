// The same file in Imperator MenuBarFolders and Imperator DockFolders, as Array+Merging.swift is.
import Testing
#if canImport(MenuBarFolders)
@testable import MenuBarFolders   // the DockFolders tests are built together with the code
#endif

struct MergingTests {
    private struct Row: Equatable {
        let name: String
        let path: String
        var bundleID = ""
        var from = "scan"
    }

    private func merged(_ list: [Row], _ others: [Row]) -> [Row] {
        list.merging(others, identity: \.path) { $0.name < $1.name }
    }

    @Test func anAppChosenDuringTheScanStaysInTheList() {
        let chosen = Row(name: "Game", path: "/Volumes/SSD/a/b/c/Game.app", from: "chosen")
        let scan = [Row(name: "Mail", path: "/Mail.app"), Row(name: "Calendar", path: "/Calendar.app")]
        #expect(merged(scan, [chosen]).map(\.name) == ["Calendar", "Game", "Mail"])
    }

    @Test func anAppInBothIsOneRowAndItIsTheListsOwn() {
        let scan = [Row(name: "Safari", path: "/Safari.app")]
        let chosen = [Row(name: "Safari", path: "/Safari.app", from: "chosen")]
        #expect(merged(scan, chosen) == scan)
    }

    @Test func anAppTheListHoldsTwiceIsOneRow() {
        let scan = [Row(name: "Mail", path: "/Mail.app"), Row(name: "Mail", path: "/Mail.app", from: "again")]
        #expect(merged(scan, []) == [scan[0]])
    }

    /// Two versions of Xcode share a bundle id. DockFolders tells apps apart by path and lists both.
    @Test func whatMakesTwoRowsTheSameAppIsPassedIn() {
        let xcode = Row(name: "Xcode", path: "/Xcode.app", bundleID: "com.apple.dt.Xcode")
        let beta = Row(name: "Xcode-beta", path: "/Xcode-beta.app", bundleID: "com.apple.dt.Xcode")
        #expect([xcode].merging([beta], identity: \.path) { $0.name < $1.name } == [xcode, beta])
        #expect([xcode].merging([beta], identity: \.bundleID) { $0.name < $1.name } == [xcode])
    }

    @Test func theOrderIsPassedIn() {
        let list = [Row(name: "A", path: "/A.app"), Row(name: "C", path: "/C.app")]
        let others = [Row(name: "B", path: "/B.app")]
        #expect(list.merging(others, identity: \.path) { $0.name > $1.name }.map(\.name) == ["C", "B", "A"])
    }
}
