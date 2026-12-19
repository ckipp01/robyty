import Foundation
import RobytyCore

@MainActor
enum IceTests {
    static func run() {
        T.test("iceFreezeFromTodayMovesItemAndResetsStay") {
            let clock = TestClock(Fixtures.noon(Fixtures.tuesday))
            let (store, _) = try Harness.fresh(clock: clock, skipWeekends: false)
            let id = Harness.add(store, "someday maybe")
            store.complete(id, note: "nope")
            store.reopen(id)
            store.freeze(id)
            try T.ok(store.state.items.isEmpty)
            try T.eq(store.state.iced.map(\.id), [id])
            try T.eq(store.state.iced[0].nights, 0)
            try T.ok(store.state.iced[0].isOpen)
        }

        T.test("iceFreezeWithNoteKeepsWhyOnIcedItem") {
            let clock = TestClock(Fixtures.noon(Fixtures.tuesday))
            let (store, _) = try Harness.fresh(clock: clock, skipWeekends: false)
            let id = Harness.add(store, "redo the garden")
            store.freeze(id, note: "  waiting for spring  ")
            try T.eq(store.state.iced[0].note, "waiting for spring")
            try T.ok(store.state.iced[0].isOpen)
        }

        T.test("iceFreezeBlankNoteLeavesNoteNil") {
            let clock = TestClock(Fixtures.noon(Fixtures.tuesday))
            let (store, _) = try Harness.fresh(clock: clock, skipWeekends: false)
            let id = Harness.add(store, "later")
            store.freeze(id, note: "   ")
            try T.ok(store.state.iced[0].note == nil)
        }

        T.test("iceThawClearsIceNote") {
            let clock = TestClock(Fixtures.noon(Fixtures.tuesday))
            let (store, _) = try Harness.fresh(clock: clock, skipWeekends: false)
            let id = Harness.add(store, "redo the garden")
            store.freeze(id, note: "waiting for spring")
            store.showIce()
            store.thaw(id)
            try T.eq(store.state.items.map(\.id), [id])
            try T.ok(store.state.items[0].note == nil, "the ice why doesn't follow it back")
        }

        T.test("iceCompleteReplacesIceNote") {
            let clock = TestClock(Fixtures.noon(Fixtures.tuesday))
            let (store, _) = try Harness.fresh(clock: clock, skipWeekends: false)
            let id = Harness.add(store, "redo the garden")
            store.freeze(id, note: "waiting for spring")
            store.showIce()
            store.complete(id)
            try T.ok(store.state.items[0].note == nil, "a done note is about completing, not icing")
        }

        T.test("iceCloseHintSaysIceTakesAWhy") {
            let clock = TestClock(Fixtures.noon(Fixtures.tuesday))
            let (store, _) = try Harness.fresh(clock: clock, skipWeekends: false)
            for days in [1, 2, 5] {
                store.setStayDays(days)
                try T.ok(store.closeHint.hasSuffix("drop and ice can take a why."),
                         "stay \(days): \(store.closeHint)")
            }
        }

        T.test("iceCloseChoiceKeepsWhy") {
            let clock = TestClock(Fixtures.noon(Fixtures.tuesday))
            let (store, _) = try Harness.fresh(clock: clock, skipWeekends: false)
            let id = Harness.add(store, "big refactor")
            store.beginClose()
            store.choose(id: id, .ice)
            store.dropNotes[id] = " after the release "
            store.finishClose()
            try T.eq(store.state.iced.map(\.id), [id])
            try T.eq(store.state.iced[0].note, "after the release")
        }

        T.test("iceItemsNeverAgeOrExpire") {
            let root = try Harness.makeRoot()
            let old = Harness.lastDay("parked idea", now: Fixtures.noon(Fixtures.thursday), stayDays: 2)
            try Harness.writeLive(
                BoardState(date: Fixtures.thursday, stayDays: 2, skipWeekends: false, iced: [old]),
                root: root
            )
            let store = Harness.open(root: root, clock: TestClock(Fixtures.noon(Fixtures.nextMonday)))
            try T.eq(store.state.date, Fixtures.nextMonday)
            try T.eq(store.state.iced.map(\.text), ["parked idea"])
            // ice does not touch nights
            try T.eq(store.state.iced[0].nights, old.nights)
            try T.ok(store.lastDropped.isEmpty)
            let files = try FileManager.default.contentsOfDirectory(
                at: root.appendingPathComponent("archive"),
                includingPropertiesForKeys: nil
            )
            try T.ok(files.isEmpty, "iced items are never archived")
        }

        T.test("iceSurvivesManualClose") {
            let clock = TestClock(Fixtures.noon(Fixtures.tuesday))
            let (store, _) = try Harness.fresh(clock: clock, skipWeekends: false)
            let id = Harness.add(store, "cold")
            store.freeze(id)
            _ = Harness.add(store, "hot")
            store.beginClose()
            store.dropRest()
            try T.eq(store.state.iced.map(\.text), ["cold"])
        }

        T.test("iceTabAddRenameContextAndDrop") {
            let clock = TestClock(Fixtures.noon(Fixtures.tuesday))
            let (store, _) = try Harness.fresh(clock: clock, skipWeekends: false)
            store.showIce()
            try T.eq(store.headerLabel, "on ice")
            store.draft = "learn the bandura"
            store.addDraft()
            try T.ok(store.state.items.isEmpty)
            try T.ok(store.state.pending.isEmpty)
            try T.eq(store.state.iced.count, 1)
            try T.eq(store.visibleOpen.count, 1)
            // ice shows no progress
            try T.eq(store.progressTotal, 0)
            let id = store.state.iced[0].id

            store.rename(id, to: "learn the bandura properly")
            store.setContext(id, to: "after the move")
            try T.eq(store.state.iced[0].text, "learn the bandura properly")
            try T.eq(store.state.iced[0].context, "after the move")

            store.dismiss(id, note: "not happening")
            try T.ok(store.state.iced.isEmpty)
            try T.eq(store.state.dismissed.map(\.note), ["not happening"])
        }

        T.test("iceFreezeFromTomorrow") {
            let clock = TestClock(Fixtures.noon(Fixtures.tuesday))
            let (store, _) = try Harness.fresh(clock: clock, skipWeekends: false)
            store.showTomorrow()
            store.draft = "later"
            store.addDraft()
            let id = store.state.pending[0].id
            store.freeze(id)
            try T.ok(store.state.pending.isEmpty)
            try T.eq(store.state.iced.map(\.id), [id])
        }

        T.test("iceThawReturnsToTodayWithFreshStay") {
            let root = try Harness.makeRoot()
            // Created weeks before today: without `thawed_at`, inherited-carry
            // would age it from `created_at` and expire it the next night.
            let old = Item.make("dusty", now: Fixtures.noon("2026-08-03"))
            try Harness.writeLive(
                BoardState(date: Fixtures.tuesday, stayDays: 3, skipWeekends: false, iced: [old]),
                root: root
            )
            let clock = TestClock(Fixtures.noon(Fixtures.tuesday))
            var store = Harness.open(root: root, clock: clock)
            store.showIce()
            store.thaw(old.id)
            try T.ok(store.state.iced.isEmpty)
            try T.eq(store.state.items.map(\.id), [old.id])
            try T.eq(store.state.items[0].nights, 0)
            // thaw leaves you on the ice tab
            try T.eq(store.tab, BoardTab.ice)

            store = Harness.open(root: root, clock: clock)
            // reload same day keeps a fresh stay
            try T.eq(store.state.items[0].nights, 0)

            store = Harness.open(root: root, clock: TestClock(Fixtures.noon(Fixtures.wednesday)))
            try T.eq(store.state.items.map(\.text), ["dusty"])
            try T.eq(store.state.items[0].nights, 1)
            try T.ok(store.lastDropped.isEmpty)
        }

        T.test("iceCompleteCountsAsDoneToday") {
            let clock = TestClock(Fixtures.noon(Fixtures.tuesday))
            let (store, root) = try Harness.fresh(clock: clock, skipWeekends: false)
            let id = Harness.add(store, "finally")
            store.freeze(id)
            store.showIce()
            store.complete(id, note: "rainy day")
            try T.ok(store.state.iced.isEmpty)
            try T.eq(store.state.done.map(\.id), [id])
            try T.eq(store.state.done[0].note, "rainy day")
            try T.eq(store.overview.thisWeek, 1)

            store.showToday()
            store.beginClose()
            let archive = try Harness.readArchive(root: root, date: Fixtures.tuesday)
            try T.eq(archive.completed.map(\.text), ["finally"])
        }

        T.test("iceCloseChoiceParksEvenOnLastDay") {
            let root = try Harness.makeRoot()
            let last = Harness.lastDay("last chance", now: Fixtures.noon(Fixtures.monday), stayDays: 2)
            let keep = Item.make("keep", now: Fixtures.noon(Fixtures.tuesday))
            try Harness.writeLive(
                BoardState(date: Fixtures.tuesday, stayDays: 2, skipWeekends: false, items: [last, keep]),
                root: root
            )
            let store = Harness.open(root: root, clock: TestClock(Fixtures.noon(Fixtures.tuesday)))
            store.beginClose()
            try T.eq(store.choices[last.id], Optional(CloseChoice.drop))
            store.choose(id: last.id, .ice)
            store.choose(id: keep.id, .keep)
            store.finishClose()
            try T.ok(!store.isClosing)
            try T.eq(store.state.iced.map(\.text), ["last chance"])
            try T.eq(store.state.iced[0].nights, 0)
            try T.eq(store.state.pending.map(\.text), ["keep"])
            let archive = try Harness.readArchive(root: root, date: Fixtures.tuesday)
            try T.ok(archive.dropped.isEmpty, "iced at close is not a drop")
        }

        T.test("iceFreezeLastOpenItemMidCloseFinishesClose") {
            let clock = TestClock(Fixtures.noon(Fixtures.tuesday))
            let (store, _) = try Harness.fresh(clock: clock, skipWeekends: false)
            let id = Harness.add(store, "only one")
            store.beginClose()
            store.freeze(id)
            try T.ok(!store.isClosing)
            try T.eq(store.state.iced.map(\.text), ["only one"])
        }

        T.test("iceJSONMissingKeyAndThawedAtRoundTrip") {
            let legacy = """
            {"version":1,"date":"2026-08-25","items":[],"pending":[]}
            """
            let decoded = try Codec.decoder().decode(BoardState.self, from: Data(legacy.utf8))
            try T.ok(decoded.iced.isEmpty)

            var item = Item.make("x", now: Fixtures.noon(Fixtures.monday))
            let plain = try Codec.encoder().encode(item)
            try T.ok(!String(decoding: plain, as: UTF8.self).contains("thawed_at"))
            item.thawedAt = Fixtures.noon(Fixtures.tuesday)
            let state = BoardState(date: Fixtures.tuesday, iced: [item])
            let round = try Codec.decoder().decode(BoardState.self, from: Codec.encoder().encode(state))
            try T.eq(round.iced, [item])
        }
    }
}
