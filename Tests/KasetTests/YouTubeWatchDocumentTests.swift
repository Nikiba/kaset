import Foundation
import Testing
@testable import Kaset

@Suite("YouTube watch document", .tags(.service))
struct YouTubeWatchDocumentTests {
    private let document = YouTubeWatchDocument(videoId: "abc", pendingSeek: nil, token: 7)

    @Test("The embed URL carries autoplay, origin and token")
    func urlCarriesToken() throws {
        let url = try #require(self.document.url)
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(components.host == "www.youtube.com")
        #expect(components.path == "/embed/abc")
        #expect(components.queryItems?.contains(URLQueryItem(name: "autoplay", value: "1")) == true)
        #expect(components.queryItems?.contains(URLQueryItem(name: "vq", value: "hd720")) == true)
        #expect(components.queryItems?.contains(URLQueryItem(name: "origin", value: "https://example.com")) == true)
        #expect(WebPlaybackDocumentGeneration.generation(from: url) == 7)
        #expect(components.fragment == nil)
        let request = try #require(self.document.request)
        #expect(request.value(forHTTPHeaderField: "Referer") == "https://example.com/")
    }

    @Test("An explicit quality is kept in the embed URL and auto omits vq")
    func explicitQuality() throws {
        let pinned = YouTubeWatchDocument(videoId: "abc", pendingSeek: nil, token: 7, quality: "hd1080")
        let pinnedURL = try #require(pinned.url)
        let pinnedComponents = try #require(URLComponents(url: pinnedURL, resolvingAgainstBaseURL: false))
        #expect(pinnedComponents.queryItems?.contains(URLQueryItem(name: "vq", value: "hd1080")) == true)

        let auto = YouTubeWatchDocument(videoId: "abc", pendingSeek: nil, token: 7, quality: "auto")
        let autoURL = try #require(auto.url)
        let autoComponents = try #require(URLComponents(url: autoURL, resolvingAgainstBaseURL: false))
        #expect(autoComponents.queryItems?.contains { $0.name == "vq" } == false)
    }

    @Test("The watch fallback document keeps the token and carries no embed referer")
    func watchFallbackDocument() throws {
        var fallback = YouTubeWatchDocument(videoId: "abc", pendingSeek: 12, token: 7, useEmbed: false)
        let url = try #require(fallback.url)
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(components.path == "/watch")
        #expect(components.queryItems?.contains(URLQueryItem(name: "v", value: "abc")) == true)
        #expect(WebPlaybackDocumentGeneration.generation(from: url) == 7)
        #expect(components.fragment == "\(WebPlaybackDocumentGeneration.urlQueryKey)=7")
        let request = try #require(fallback.request)
        #expect(request.value(forHTTPHeaderField: "Referer") == nil)
        let validates = fallback.validate(Self.response(url, status: 200))
        #expect(validates)
    }

    @Test("Navigation policy allows its own document and cancels foreign, stale, or finished navigations")
    func navigationPolicy() throws {
        let own = try #require(self.document.url)
        let unbound = try #require(URL(string: "https://www.youtube.com/embed/abc"))
        let foreign = try #require(URL(string: "https://example.com/embed/abc"))
        let stale = try #require(URL(string: "https://www.youtube.com/embed/abc?\(WebPlaybackDocumentGeneration.urlQueryKey)=8"))

        #expect(self.document.policy(for: URLRequest(url: own), currentURL: nil) == .allow)
        #expect(self.document.policy(for: URLRequest(url: foreign), currentURL: nil) == .cancel)
        #expect(self.document.policy(for: URLRequest(url: stale), currentURL: nil) == .cancel)
        #expect(self.document.policy(for: URLRequest(url: unbound), currentURL: own) == .cancel)

        var finished = self.document
        finished.stage = .finished
        #expect(finished.policy(for: URLRequest(url: own), currentURL: nil) == .cancel)
    }

    @Test("Only a validated, committed embed response accepts bridge messages for its token")
    func validationAndCommit() throws {
        var document = self.document
        let own = try #require(document.url)
        let otherVideo = try #require(URL(string: "https://www.youtube.com/embed/xyz?\(WebPlaybackDocumentGeneration.urlQueryKey)=7"))

        let rejectsError = document.validate(Self.response(own, status: 404))
        let rejectsOtherVideo = document.validate(Self.response(otherVideo, status: 200))
        #expect(!rejectsError && !rejectsOtherVideo)
        #expect(!document.accepts(messageToken: 7))

        let acceptsOwn = document.validate(Self.response(own, status: 200))
        #expect(acceptsOwn)
        #expect(document.stage == .validated)
        document.commit(url: own)
        #expect(document.isCommitted)
        #expect(document.accepts(messageToken: 7))
        #expect(!document.accepts(messageToken: 8))
        #expect(!document.accepts(messageToken: nil))
    }

    @Test("A consent interstitial commits as an intermediary that rebinds and adopts the follow-up navigation")
    func intermediaryCommit() throws {
        var document = self.document
        let consent = try #require(URL(string: "https://consent.youtube.com/m?continue=watch"))
        let embed = try #require(URL(string: "https://www.youtube.com/embed/abc"))

        document.commit(url: consent)

        #expect(document.stage == .intermediary)
        #expect(!document.isCommitted)
        #expect(document.adopts(url: embed))
        #expect(!self.document.adopts(url: embed))
        guard case let .rebind(request) = document.policy(for: URLRequest(url: embed), currentURL: consent) else {
            Issue.record("The follow-up embed request was not rebound to the document token")
            return
        }
        #expect(WebPlaybackDocumentGeneration.generation(from: request.url) == 7)
    }

    private static func response(_ url: URL, status: Int) -> URLResponse {
        HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil) ?? URLResponse()
    }
}
