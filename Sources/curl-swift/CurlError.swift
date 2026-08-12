#if CURL_SWIFT_NATIVE
import Foundation

public enum CURLError: Error {
    case `internal`(code: Int, str: String)
}
#endif
