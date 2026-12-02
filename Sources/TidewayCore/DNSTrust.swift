import Foundation
import Security

public enum DNSTrust {
    /// Only public certificates belong here. Validate before core can echo an
    /// invalid PEM in an error; never admit keys, arbitrary text or file paths.
    public static func validate(_ text:String) throws {
        guard text.utf8.count<=65536 else {throw TidewayError.invalid("DNS 信任憑證最多 64 KiB")}
        var remaining=text.trimmingCharacters(in:.whitespacesAndNewlines),count=0
        let begin="-----BEGIN CERTIFICATE-----",end="-----END CERTIFICATE-----"
        while !remaining.isEmpty {
            guard count<16,remaining.hasPrefix(begin),let finish=remaining.range(of:end) else {throw TidewayError.invalid("DNS 信任欄只接受 CERTIFICATE PEM，不接受私鑰或其他文字")}
            let body=String(remaining[remaining.index(remaining.startIndex,offsetBy:begin.count)..<finish.lowerBound]).filter {!$0.isWhitespace}
            guard let bytes=Data(base64Encoded:body),!bytes.isEmpty,SecCertificateCreateWithData(nil,bytes as CFData) != nil else {throw TidewayError.invalid("DNS 信任憑證無法解碼")}
            count+=1;remaining=String(remaining[finish.upperBound...]).trimmingCharacters(in:.whitespacesAndNewlines)
        }
        guard count>0 else {throw TidewayError.invalid("DNS 信任憑證不可空白")}
    }
}
