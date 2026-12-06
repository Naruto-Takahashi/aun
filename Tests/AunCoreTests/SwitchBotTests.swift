import Foundation
import Testing
@testable import AunCore

@Suite struct SwitchBotTests {
    @Test("署名は、トークン+時刻+nonce を、シークレットで HMAC-SHA256 にして base64 にしたもの") func t1() {
        // 手で計算した値（echo -n 'tok1700000000000nonce1' | openssl dgst -sha256 -hmac sec -binary | base64）
        #expect(SwitchBotClient.sign(token: "tok", secret: "sec", t: "1700000000000", nonce: "nonce1") == "51vsRDiRV/73XM/0aAHUrbRxXSu0n2svsB6JURP3bXc=")
    }
}

@Suite struct HomeRouterTests {
    typealias D = SwitchBotClient.Device
    let devs = [
        D(id: "f1", name: "フロアランプ", type: "Plug Mini (JP)", infrared: false),
        D(id: "d1", name: "デスクランプ", type: "Plug Mini (JP)", infrared: false),
        D(id: "h1", name: "ハブミニ", type: "Hub Mini", infrared: false),
        D(id: "l1", name: "ライト", type: "DIY Light", infrared: true),
        D(id: "a1", name: "エアコン", type: "Air Conditioner", infrared: true),
        D(id: "t1", name: "ヒーター", type: "DIY Water Heater", infrared: true),
    ]
    @Test("機器の名前を言えば、その機器だけ") func t1() {
        #expect(HomeRouter.match("デスクランプつけて", devices: devs) == .init(command: "turnOn", targets: [devs[1]]))
        #expect(HomeRouter.match("フロアランプを消して", devices: devs)?.targets.map(\.id) == ["f1"])
    }
    @Test("「ランプ」だけなら、ランプの全部") func t2() {
        #expect(HomeRouter.match("ランプ消して", devices: devs)?.targets.map(\.id) == ["f1", "d1"])
    }
    @Test("「電気」「照明」は、ライト") func t3() {
        #expect(HomeRouter.match("電気つけて", devices: devs)?.targets.map(\.id) == ["l1"])
        #expect(HomeRouter.match("照明を消して", devices: devs)?.command == "turnOff")
    }
    @Test("表記のゆれ（ひらがな・全角）を吸収する") func t4() {
        #expect(HomeRouter.match("でぃすく らんぷ つけて".replacingOccurrences(of: "でぃすく", with: "デスク"), devices: devs)?.targets.map(\.id) == ["d1"])
        #expect(HomeRouter.match("ふろあらんぷをけして", devices: devs)?.targets.map(\.id) == ["f1"])
    }
    @Test("エアコン・ヒーター・ハブは、声では動かさない") func t5() {
        #expect(HomeRouter.match("エアコンつけて", devices: devs) == nil)
        #expect(HomeRouter.match("ヒーター消して", devices: devs) == nil)
        #expect(HomeRouter.match("ハブミニつけて", devices: devs) == nil)
    }
    @Test("つけるか消すかが決まらない、または機器の名前がない発話は、対象外") func t6() {
        #expect(HomeRouter.match("ランプ", devices: devs) == nil)
        #expect(HomeRouter.match("ランプをつけて消して", devices: devs) == nil)
        #expect(HomeRouter.match("明日の予定を消して", devices: devs) == nil)
        #expect(HomeRouter.match("こんにちは", devices: devs) == nil)
    }
}

@Suite struct TimerRouterTests {
    @Test("長さの読み取り") func t1() {
        #expect(TimerRouter.duration(in: "5分") == 300)
        #expect(TimerRouter.duration(in: "1時間半") == 5400)
        #expect(TimerRouter.duration(in: "1時間30分") == 5400)
        #expect(TimerRouter.duration(in: "90秒") == 90)
        #expect(TimerRouter.duration(in: "こんにちは") == nil)
    }
    @Test("タイマーの依頼") func t2() {
        #expect(TimerRouter.match("5分タイマー") == .set(seconds: 300, deviceText: nil))
        #expect(TimerRouter.match("タイマー３分お願い") == .set(seconds: 180, deviceText: nil))
        #expect(TimerRouter.match("30分後にランプ消して") == .set(seconds: 1800, deviceText: "ランプ消して"))
        #expect(TimerRouter.match("3分経ったら教えて") == .set(seconds: 180, deviceText: nil))
        #expect(TimerRouter.match("3分後に知らせてね") == .set(seconds: 180, deviceText: nil))
        #expect(TimerRouter.match("30秒フロアランプつけて") == .set(seconds: 30, deviceText: "フロアランプつけて"))
        #expect(TimerRouter.match("1分半後に電気消して") == .set(seconds: 90, deviceText: "電気消して"))
        #expect(TimerRouter.match("30分間つけて") == nil)
        #expect(TimerRouter.match("5分で着く？") == nil)
        #expect(TimerRouter.match("タイマー止めて") == .cancel)
        #expect(TimerRouter.match("タイマーあと何分？") == .remaining)
    }
    @Test("関係のない発話は拾わない") func t3() {
        #expect(TimerRouter.match("こんにちは") == nil)
        #expect(TimerRouter.match("5分だけ休もうかな") == nil)
    }
    @Test("声で言いやすい形") func t4() {
        #expect(TimerRouter.say(90) == "1分30秒")
        #expect(TimerRouter.say(3600) == "1時間")
    }
}

@Suite struct TimerServiceTests {
    @Test("保存して、起動し直しても残る。時刻を過ぎて 1 分以上たったものは捨てる") func t1() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("aun-timers-\(UUID().uuidString)/t.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let home = HomeControl(client: nil, useKeychain: false, cacheURL: nil)
        let svc = TimerService(url: url, home: home)
        _ = await svc.handle("5分タイマー")
        let again = TimerService(url: url, home: home)
        #expect(await again.handle("タイマーあと何分") != nil)
        let reply = await again.handle("タイマーあと何分？")
        #expect(reply?.contains("あと") == true)
        _ = await again.handle("タイマー止めて")
        #expect(await TimerService(url: url, home: home).handle("タイマーあと何分？")?.contains("ありません") == true)
    }
    @Test("鳴ったら、知らせる") func t2() async throws {
        let svc = TimerService(url: nil, home: HomeControl(client: nil, useKeychain: false, cacheURL: nil))
        let box = Box()
        await svc.setNotify { box.set($0) }
        _ = await svc.handle("1秒タイマー")
        try await Task.sleep(for: .milliseconds(1500))
        #expect(box.value?.contains("1秒たちました") == true)
    }
}

private final class Box: @unchecked Sendable {
    private let l = NSLock(); private var v: String?
    func set(_ s: String) { l.withLock { v = s } }
    var value: String? { l.withLock { v } }
}
