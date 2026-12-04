"""Verify production request encoders against independent crypto goldens on Mac.

The Swift harness calls the real @concurrent helpers from MainActor and checks
their execution thread via their trace hooks. No network or credentials needed.
The fixed AES/RSA vectors were independently calculated with Python cryptography.
"""

from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]


def declaration(source, signature):
    start = source.index(signature)
    opening = source.index("{", start)
    depth, end = 1, opening + 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]


HARNESS = r'''
import CommonCrypto
import CryptoKit
import Foundation
import Security

nonisolated enum APIError: Error { case requestEncoding }
nonisolated enum PlaybackPerformanceTrace {
    static func begin(_ name: StaticString, songID: Int = 0) -> Int? {
        precondition(!Thread.isMainThread, "Request crypto ran on the main thread")
        return nil
    }
    static func end(_ name: StaticString, _ interval: Int?) {
        precondition(!Thread.isMainThread, "Request crypto returned to main mid-work")
    }
}

@MainActor final class NeteaseDirectClient {
    // ENCODERS
}

@main struct Regression {
    @MainActor static func main() async throws {
        let vectors = [
            (
                uri: "/api/song/enhance/player/url/v1",
                json: #"{"encodeType":"flac","ids":"[12345]","level":"exhigh"}"#,
                eapi: "FA90B329E9614F79E79598F37DC2EDB487F00D1BC4C9B24CD57E6C318B9073567565D994EF3A89F5356C243F90D8099D485DB260FA577059C3E1CFBFB3B6E9C152635FFC5CE77900E0AA41FCBC3A1A055D6B922CC9A41E58D1E22EF8FDF01C84667B503A32C6C2CF207B99D6B91F047B232F53B1B56DA58C580225C389C5FE97CB034F56B154043C3D89B6646B3001B3",
                weapi: "GyZbnPIudWJywrvO/br4F9yHyDJHL0zoPylMubSiVrN3JRsW+8P1uCUrUfFigRXPoDtfDIlVOB6FopvLMj4Iok88BJhU6MBU/BfcO6BYsh/jtx+xCeFamu1Ylc/pHkJD"
            ),
            (
                uri: "/api/test",
                json: #"{"text":"中文 🎵 + / = &","value":0}"#,
                eapi: "4DC723619A991588865191FD2F319BAD79395D7A3F5CF04A611B5E255E942DF8B65D96FACE91725DC1D9576D706002007144CE1AA925B1BA110D92A51CCCEBD1D6DAA39BE699D6710D7BECE8020DE8217836563CA4282E36C1D25BD8F2B2F5635929A464007F140B888614C9F4B54370",
                weapi: "SnovixaR5/I9iKzq6QfOgdzNvhGdmO+2/BagmHxva64ei/77kSib5HtHcbPgNZjEXz9eBcIQFxs+4GpsUt+X/gDMmRL9D6hqLW/H4bhH2P4="
            )
        ]
        let expectedRSA = "d15a1683c992095d0c234c19966605c5c5964911268bbeda8cb8d08d834913e59d53b32358903a121b5fca784c1f5ae44951fd02524df58ecc98e52cc7cf8689b42c2e93ddf05b0592512d87f5960467e2f086c018849d76014d323500e30f13ef4cafbb0cf5a66731a3f1776c75ca35d0062dac70a3e33245afabcf47938487"
        for vector in vectors {
            let eapi = try await NeteaseDirectClient.encodedEAPIParameters(
                uri: vector.uri, json: vector.json
            )
            precondition(eapi == vector.eapi, "EAPI ciphertext changed")
            let weapi = try await NeteaseDirectClient.encodedWEAPIParameters(
                json: vector.json, secretKey: "abcdefghijklmnop"
            )
            precondition(weapi.params == vector.weapi, "WEAPI AES ciphertext changed")
            precondition(weapi.encSecKey == expectedRSA, "WEAPI RSA ciphertext changed")
        }

        let form = NeteaseDirectClient.formEncodedData([
            "params": "a+b/c==", "encSecKey": "00 ab"
        ])
        precondition(String(data: form, encoding: .utf8)
            == "encSecKey=00%20ab&params=a%2Bb%2Fc%3D%3D")

        for usesEAPI in [true, false] {
            let canceled = Task { @MainActor in
                if usesEAPI {
                    _ = try await NeteaseDirectClient.encodedEAPIParameters(
                        uri: "/api/test", json: "{}"
                    )
                } else {
                    _ = try await NeteaseDirectClient.encodedWEAPIParameters(
                        json: "{}", secretKey: "abcdefghijklmnop"
                    )
                }
            }
            canceled.cancel()
            do {
                try await canceled.value
                fatalError("Canceled request still encoded")
            } catch is CancellationError {
                // Expected: old requests do not proceed to network sending.
            }
        }
        print("PASS: EAPI/WEAPI ciphertext goldens, Unicode, form bytes, background execution, cancellation")
    }
}
'''


@unittest.skipUnless(sys.platform == "darwin" and shutil.which("swiftc"),
                     "Mac Swift compiler with CommonCrypto/Security is required")
class RequestEncodingTests(unittest.TestCase):
    def test_ciphertext_and_background_execution(self):
        source = (ROOT / "MeloX/Core/Networking/NeteaseDirectClient.swift").read_text()
        concurrent = "\n".join(declaration(source, signature).replace(
            "private nonisolated static func", "nonisolated static func", 1
        ) for signature in (
            "@concurrent\n    private nonisolated static func encodedEAPIParameters(",
            "@concurrent\n    private nonisolated static func encodedWEAPIParameters(",
        ))
        synchronous = "\n".join(declaration(source, signature) for signature in (
            "private nonisolated static func aesECB(",
            "private nonisolated static func aesCBC(",
            "private nonisolated static func rsaEncryptWeapiSecret(",
            "static func formEncodedData(",
            "private static func encodeURIComponent(",
        ))
        public_key = re.search(
            r"    private nonisolated static let weapiPublicKey = .*", source
        ).group(0)
        harness = HARNESS.replace("// ENCODERS", "\n".join((
            concurrent, synchronous, public_key
        )))
        with tempfile.TemporaryDirectory() as directory:
            swift = Path(directory) / "main.swift"
            swift.write_text(harness)
            executable = Path(directory) / "regression"
            result = subprocess.run(
                ["swiftc", "-parse-as-library", "-swift-version", "5",
                 "-strict-concurrency=complete", "-default-isolation", "MainActor",
                 "-enable-upcoming-feature", "NonisolatedNonsendingByDefault",
                 str(swift), "-o", str(executable)],
                capture_output=True, text=True,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            result = subprocess.run([str(executable)], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            print(result.stdout.strip())


if __name__ == "__main__":
    unittest.main()
