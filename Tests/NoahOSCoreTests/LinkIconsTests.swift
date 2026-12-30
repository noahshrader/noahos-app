import Foundation
import Testing
@testable import NoahOSCore

@Suite struct LinkIconsTests {
    private func url(_ text: String) -> URL { URL(string: text)! }
    private let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0])

    @Test func aSiteIsItsHostWithoutWww() {
        #expect(LinkIcons.site(of: url("https://www.Example.com/a/b?c=d")) == "example.com")
        #expect(LinkIcons.site(of: url("http://docs.github.com/en")) == "docs.github.com")
        #expect(LinkIcons.site(of: url("https://example.com:8443/")) == "example.com")
    }

    @Test func onlyAPublicWebSiteIsAsked() {
        for link in ["mailto:a@b.com", "file:///Users/a/b.png", "https://localhost/", "https://192.168.1.10/admin", "https://printer.local/", "https://intranet/", "https://[::1]/", "obsidian://open?workspace=x"] {
            #expect(LinkIcons.site(of: url(link)) == nil, "\(link)")
        }
    }

    @Test func theIconsAPageNamesAreTriedNearestTheSizeWantedFirst() {
        let html = """
        <html><head>
        <link rel="stylesheet" href="/a.css">
        <link rel="icon" sizes="16x16" href="/16.png">
        <link rel="shortcut icon" href="/old.ico">
        <link rel='icon' type='image/png' sizes='32x32' href='/32.png'>
        <link rel="apple-touch-icon" sizes="180x180" href="/touch.png">
        </head><body><link rel="icon" href="/in-body.png"></body></html>
        """
        let found = LinkIcons.candidates(inPage: html, at: url("https://example.com/"))
        #expect(found.map(\.absoluteString) == ["https://example.com/32.png", "https://example.com/16.png", "https://example.com/old.ico", "https://example.com/touch.png"])
    }

    @Test func aPageWithNoIconsHasTheRootsAndAnSvgIsLeftOut() {
        #expect(LinkIcons.candidates(inPage: "<html><head><title>x</title></head>", at: url("https://example.com/")).map(\.absoluteString) == ["https://example.com/favicon.ico"])
        let svg = #"<link rel="icon" type="image/svg+xml" href="/icon.svg"><link rel="icon" href="//cdn.example.net/i.png?a=1&amp;b=2">"#
        #expect(LinkIcons.candidates(inPage: svg, at: url("https://example.com/")).map(\.absoluteString) == ["https://cdn.example.net/i.png?a=1&b=2", "https://example.com/favicon.ico"])
    }

    @Test func aPictureIsAnIconByItsBytesAndNotTooBig() {
        #expect(LinkIcons.isIcon(png))
        #expect(LinkIcons.isIcon(Data([0, 0, 1, 0, 1, 0, 16, 16])))                  // an .ico
        #expect(LinkIcons.isIcon(Data([0xFF, 0xD8, 0xFF, 0xE0])))                    // a JPEG
        #expect(!LinkIcons.isIcon(Data("<html>Not found</html>".utf8)))            // an error page sent with a good status
        #expect(!LinkIcons.isIcon(Data()))
        #expect(!LinkIcons.isIcon(png + Data(count: LinkIcons.maxIconBytes)))
    }

    @Test func theIconIsLookedForAtTheSitesRootOverHttpsWhateverPageWasLinked() async {
        let asked = Asked()
        let page = #"<head><link rel="icon" href="/static/i.png"></head>"#
        let found = await LinkIcons.find(forSiteOf: url("http://www.example.com:8080/deep/page?x=1#top")) { link, _, _, _ in
            await asked.add(link.absoluteString)
            if link.absoluteString == "https://www.example.com/" { return Data(page.utf8) }
            return link.absoluteString == "https://www.example.com/static/i.png" ? self.png : nil
        }
        #expect(found == .icon(png))
        #expect(await asked.all == ["https://www.example.com/", "https://www.example.com/static/i.png"])
    }

    @Test func aSiteThatRefusesItsPageStillHasItsFaviconIco() async {
        let ico = Data([0, 0, 1, 0, 1, 0])
        let found = await LinkIcons.find(forSiteOf: url("https://example.com/private")) { link, _, _, _ in link.path == "/favicon.ico" ? ico : nil }
        #expect(found == .icon(ico))
    }

    @Test func aSiteThatAnsweredAndHasNoIconIsAbsentButOneThatDidNotAnswerIsNotHeldAgainstIt() async {
        let none = await LinkIcons.find(forSiteOf: url("https://example.com/")) { _, _, _, _ in Data("<html>nope</html>".utf8) }
        #expect(none == .absent)
        let refused = await LinkIcons.find(forSiteOf: url("https://example.com/")) { _, _, _, _ in nil }
        #expect(refused == .absent)
        let offline = await LinkIcons.find(forSiteOf: url("https://example.com/")) { _, _, _, _ in throw URLError(.notConnectedToInternet) }
        #expect(offline == .unreachable)
        let notASite = await LinkIcons.find(forSiteOf: url("https://192.168.0.1/")) { _, _, _, _ in throw URLError(.cannotFindHost) }
        #expect(notASite == .absent)      // never asked
    }
}

private actor Asked {
    private(set) var all: [String] = []
    func add(_ link: String) { all.append(link) }
}
