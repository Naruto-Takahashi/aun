import Foundation
import Testing
@testable import AunCore

@Suite struct SwitchBotTests {
    @Test("署名は、トークン+時刻+nonce を、シークレットで HMAC-SHA256 にして base64 にしたもの") func t1() {
        // 手で計算した値（echo -n 'tok1700000000000nonce1' | openssl dgst -sha256 -hmac sec -binary | base64）
        #expect(SwitchBotClient.sign(token: "tok", secret: "sec", t: "1700000000000", nonce: "nonce1") == "51vsRDiRV/73XM/0aAHUrbRxXSu0n2svsB6JURP3bXc=")
    }
}
