import Testing
@testable import DiskmngCore
@testable import DiskmngUI

@MainActor
struct NavigationTests {
    @Test(arguments: ["Movies", "Developer"])
    func deepJumpKeepsColumnsOnlyAtOrigin(first: String) {
        let model = Sample.model()
        model.section = .disk
        model.mode = .list
        let initial = Sample.path(first)
        let parent = Sample.path("Developer")
        let child = Sample.path("Developer", "Movies")
        model.pick(initial)
        model.showColumns([initial])
        model.mode = .treemap
        model.activate(child)
        model.mode = .list
        model.goBack()
        #expect(model.current?.path == parent)
        #expect(model.columns.isEmpty)
        #expect(model.selection == [child])
        #expect(model.chosen.map(\.path) == [child])
        model.goBack()
        #expect(model.current?.path == Sample.root)
        #expect(model.columns == [initial])
        #expect(model.selection == [initial])
    }

    @Test func commandTakesPriorityOverShift() {
        let model = Sample.model()
        let a = Sample.path("Developer"), b = Sample.path("Movies"), c = Sample.path("Library")
        model.pick(a)
        #expect(!model.click(c, in: Sample.root, modifiers: [.command, .shift], range: { [a, b, c] }))
        #expect(model.selection == [a, c])
        #expect(model.selected == c)
        #expect(!model.click(c, in: Sample.root, modifiers: .command))
        #expect(model.selected == a)
        #expect(!model.click(c, in: Sample.root, modifiers: .shift, range: { [a, b, c] }))
        #expect(model.selection == [a, b, c])
        #expect(model.selected == a)
    }
}
