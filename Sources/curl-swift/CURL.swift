#if CURL_SWIFT_NATIVE
import CCurl
import Foundation

#if os(Windows)
public typealias TimeoutValue = Int32
#else
public typealias TimeoutValue = Int
#endif

public struct Response {
    public let statusCode: Int
    public let body: Data
    public let headers: [HTTPHeader]
    public let effectiveURL: String
    public let totalResponseTime: Int
    public let totalSizeDownload: Int
}

public class CURL {
    private var handle: UnsafeMutableRawPointer!
    private var body: Data?
    public var headers: [HTTPHeader]

    public var connectTimeout: TimeoutValue = 300 {
        didSet {
            curl_easy_setopt_long(handle, CURLOPT_CONNECTTIMEOUT, connectTimeout)
        }
    }

    public var resourceTimeout: TimeoutValue = 0 {
        didSet {
            curl_easy_setopt_long(handle, CURLOPT_TIMEOUT, resourceTimeout)
        }
    }

    public var followRedirection: Bool = false {
        didSet {
            curl_easy_setopt_long(handle, CURLOPT_FOLLOWLOCATION, followRedirection ? 1 : 0)
        }
    }

    public var verifyPeer: Bool = false {
        didSet {
            curl_easy_setopt_bool(handle, CURLOPT_SSL_VERIFYPEER, verifyPeer)
        }
    }

    public var verifyHost: Bool = false {
        didSet {
            curl_easy_setopt_bool(handle, CURLOPT_SSL_VERIFYHOST, verifyHost)
        }
    }

    public init(
        method: String,
        url: String,
        body: Data? = nil,
        headers: [HTTPHeader] = [],
        verbose: Bool = false
    ) {
        handle = curl_easy_init()
        self.body = body
        var headers = headers
        if body?.count ?? 0 > 0  {
            headers.append(HTTPHeader("Expect", "")) // Disable "Expect: 100-continue" header
        }
        self.headers = headers

        curl_easy_setopt_string(handle, CURLOPT_URL, url)
        curl_easy_setopt_string(handle, CURLOPT_CUSTOMREQUEST, method)
        curl_easy_setopt_bool(handle, CURLOPT_SSL_VERIFYPEER, verifyPeer)
        curl_easy_setopt_bool(handle, CURLOPT_SSL_VERIFYHOST, verifyHost)
        curl_easy_setopt_bool(handle, CURLOPT_VERBOSE, verbose)
        curl_easy_setopt_long(handle, CURLOPT_NOSIGNAL, 1)

        curl_easy_setopt_write_func(handle, CURLOPT_WRITEFUNCTION, curl_write_callback_fn)
        curl_easy_setopt_write_func(handle, CURLOPT_HEADERFUNCTION, curl_write_callback_fn)
    }

    public func perform(share: UnsafeMutableRawPointer! = nil) throws -> Response {
        if share != nil {
            curl_easy_setopt_share(handle, share)
        }

        var headerChunk: UnsafeMutablePointer<curl_slist>! = nil
        if headers.count > 0 {
            headers.forEach {
                headerChunk = curl_slist_append(headerChunk, $0.description)
            }
            curl_easy_setopt_ptr_slist(handle, CURLOPT_HTTPHEADER, headerChunk)

        }
        defer { curl_slist_free_all(headerChunk) }

        var body = curl_memory_struct(ptr: malloc(1), size: 0)
        defer { free(body.ptr) }

        try callCCurlAndThrowCURLError {
            withUnsafeMutablePointer(to: &body) { pointer in
                curl_easy_setopt_write_data(
                    handle,
                    CURLOPT_WRITEDATA,
                    pointer
                )
            }
        }

        if var data = self.body {
            curl_easy_setopt_bool(handle, CURLOPT_POST, true)
            curl_easy_setopt_long(handle, CURLOPT_EXPECT_100_TIMEOUT_MS, 100)
            // Send the body as raw bytes. Do NOT stringify it: decoding arbitrary
            // binary (e.g. a PNG) as UTF-8 replaces every ill-formed byte with
            // U+FFFD (EF BF BD), which corrupts binary uploads. CURLOPT_COPYPOSTFIELDS
            // copies the buffer during this setopt call, so the transient pointer
            // from withUnsafeMutableBytes stays valid; POSTFIELDSIZE must be set first.
            curl_easy_setopt_long(handle, CURLOPT_POSTFIELDSIZE, TimeoutValue(data.count))
            data.withUnsafeMutableBytes { rawBuffer in
                if let baseAddress = rawBuffer.baseAddress {
                    curl_easy_setopt_ptr_char(handle, CURLOPT_COPYPOSTFIELDS, baseAddress.assumingMemoryBound(to: CChar.self))
                }
            }
        }

        var header = curl_memory_struct(ptr: malloc(1), size: 0)
        defer { free(header.ptr) }

        try callCCurlAndThrowCURLError {
            withUnsafeMutablePointer(to: &header) { pointer in
                curl_easy_setopt_write_data(
                    handle,
                    CURLOPT_HEADERDATA,
                    pointer
                )
            }
        }

        try callCCurlAndThrowCURLError {
            curl_easy_perform(handle)
        }

        return Response(
            statusCode: try get(info: CURLINFO_RESPONSE_CODE),
            body: Data(bytes: body.ptr, count: body.size),
            headers: parseHeaderData(data: Data(bytes: header.ptr, count: header.size)),
            effectiveURL: try get(info: CURLINFO_EFFECTIVE_URL),
            totalResponseTime: try get(info: CURLINFO_TOTAL_TIME_T),
            totalSizeDownload: try get(info: CURLINFO_SIZE_DOWNLOAD_T)
        )
    }

    private func get(info: CURLINFO) throws -> String {
        var stringPointer: UnsafePointer<CChar>? = nil

        try callCCurlAndThrowCURLError {
            curl_easy_getinfo_string(
                handle,
                info,
                &stringPointer
            )
        }

        guard let stringPointer = stringPointer else {
            return ""
        }

        return String(validatingUTF8: stringPointer) ?? ""
    }

    private func get(info: CURLINFO) throws -> Int {
        var value: TimeoutValue = -1

        try callCCurlAndThrowCURLError {
            withUnsafeMutablePointer(to: &value) { pointer in
                curl_easy_getinfo_long(
                    handle,
                    info,
                    pointer
                )
            }
        }

        return Int(value)
    }

    deinit {
        curl_easy_cleanup(handle)
    }
}

private func parseHeaderData(data: Data) -> [HTTPHeader] {
    guard let headerString = String(data: data, encoding: .utf8) else {
        return []
    }

    return headerString.split(whereSeparator: \.isNewline)
        .compactMap { line -> HTTPHeader? in
            let values = line.split(separator: ":")

            guard values.count > 1 else {
                return nil
            }

            let name = String(values[0]).trimmingCharacters(in: CharacterSet.whitespaces)
            let value = values[1..<values.count].joined()
                .trimmingCharacters(in: CharacterSet.whitespaces)

            return HTTPHeader(name, value)
        }
}
#endif
