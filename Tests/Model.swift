import Foundation

@main struct ModelTests {
    static func check(_ valid:Bool,_ message:String) throws {
        if !valid {throw Problem(message)}
        print("OK",message)
    }
    static func main() async throws {
        var p = Profile()
        p.provider = .custom;p.model = "unit-test"
        for address in ["http://other.invalid/v1","https://user:pass@host/path","https://host?key=bad","ftp://localhost/","https://host#fragment",""] {
            p.base = address
            try check(p.endpoint == nil,"Reject unsafe URL")
        }
        p.base = "https://example.invalid/v1/chat/completions/"
        try check(p.account == "https://example.invalid/v1/chat/completions","Suffix handling")
        let sample = Passage(label:"选文 · 第 1 页",text:"在海边看日落",pages:[0])
        let previous = [Turn(question:"接下来呢？",source:Passage(label:"第二页",text:"NOT-SHARED",pages:[1]),answer:"还有一座灯塔。")]
        let client = ModelClient(profile:p,key:"unit-test-only")
        let request = try client.request("在哪里",source:sample,history:previous)
        let body = String(data:request.httpBody!,encoding:.utf8)!
        try check(body.contains("在海边看日落") && body.contains("还有一座灯塔") && !body.contains("NOT-SHARED") && !body.contains("unit-test-only"),"Limited context")
        try check(request.value(forHTTPHeaderField:"Authorization") == "Bearer unit-test-only","Chat Completions header")
        p.provider = .anthropic; p.base = "https://example.invalid/v1/"
        let claude = try ModelClient(profile:p,key:"unit-test-only").request("解释",source:sample,history:[])
        try check(claude.url?.path == "/v1/messages" && claude.value(forHTTPHeaderField:"x-api-key") == "unit-test-only","Messages format")
        let cases = [
            (#"{"choices":[{"delta":{"content":"灯塔"}}]}"#,"灯塔"),
            (#"{"choices":[{"message":{"content":"全量回复"}}]}"#,"全量回复"),
            (#"{"delta":{"text":"Claude"}} "#,"Claude"),
            (#"{"content":[{"text":"1"},{"text":"2"}]}"#,"12")
        ]
        for (raw,expected) in cases {try check(try ModelClient.parse(raw) == expected,"Provider parser "+expected)}
        if let server = ProcessInfo.processInfo.environment["FOLIO_TEST_SERVER"] {
            guard server.hasPrefix("http://127.0.0.1:") else {throw Problem("Local loopback only")}
            for provider in [Provider.openAI,.anthropic] {
                for streaming in [true,false] {
                    p.provider = provider;p.base = server+"/v1";p.streaming = streaming
                    let c = ModelClient(profile:p,key:"unit-test-only")
                    let request = try c.request("在哪里",source:sample,history:previous)
                    let answer = try await c.complete(request){_ in }
                    try check(answer == "本地测试通过","Network round trip "+provider.rawValue+" streaming="+String(streaming))
                }
            }
            p.provider = .openAI
            for path in ["redirect","bad","error"] {
                p.base = server+"/"+path
                let c = ModelClient(profile:p,key:"unit-test-only")
                let request = try c.request("在哪里",source:sample,history:previous)
                do {
                    _ = try await c.complete(request){_ in }
                    throw Problem("Should have failed")
                } catch let e as Problem {
                    try check(e.message != "Should have failed","Handled "+path)
                }
            }
        }
    }
}
