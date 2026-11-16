import Testing
@testable import DevTools

struct CleanLinksTests {
    private func cleaned(_ link: String) -> String { CleanLinksLogic.clean(link).cleaned }

    @Test func removesUTMAndClickIDs() {
        let result = CleanLinksLogic.clean("https://example.com/page?utm_source=x&id=7&fbclid=abc&utm_medium=y&gclid=1")
        #expect(result.cleaned == "https://example.com/page?id=7")
        #expect(result.removed == ["utm_source", "fbclid", "utm_medium", "gclid"])
        #expect(result.changed && result.isLink && !result.unwrapped)
    }
    @Test func dropsQuestionMarkWhenNothingRemains() {
        #expect(cleaned("https://example.com/a?utm_source=x") == "https://example.com/a")
    }
    @Test func keepsFragmentAndDoesNotReEncode() {
        #expect(cleaned("https://example.com/a%20b?q=a%2Bb&utm_id=1#sec%201") == "https://example.com/a%20b?q=a%2Bb#sec%201")
    }
    @Test func keepsParametersWithoutValuesInOrder() {
        #expect(cleaned("https://example.com/?b&a=1&utm_x=2&c=") == "https://example.com/?b&a=1&c=")
    }
    @Test func cleanLinkIsUnchanged() {
        let result = CleanLinksLogic.clean("https://example.com/?page=2")
        #expect(!result.changed && result.removed.isEmpty)
    }
    @Test func trackerNamesAreCaseInsensitive() {
        #expect(cleaned("https://example.com/?UTM_Source=x&FBCLID=y&k=v") == "https://example.com/?k=v")
    }
    @Test func hostSpecificParametersOnlyOnThoseHosts() {
        #expect(cleaned("https://www.youtube.com/watch?v=abc&si=track&feature=share") == "https://www.youtube.com/watch?v=abc")
        #expect(cleaned("https://example.com/?si=keep&feature=keep") == "https://example.com/?si=keep&feature=keep")
        #expect(cleaned("https://open.spotify.com/track/1?si=abc") == "https://open.spotify.com/track/1")
        #expect(cleaned("https://x.com/user/status/1?s=20&t=abc") == "https://x.com/user/status/1")
    }
    @Test func hostMatchingIsNotJustSuffixText() {
        #expect(cleaned("https://notyoutube.com/watch?si=keep") == "https://notyoutube.com/watch?si=keep")
    }
    @Test func amazonRefPathAndTags() {
        #expect(cleaned("https://www.amazon.com/dp/B000/ref=sr_1_1?tag=aff-20&th=1&psc=1&keywords=x") == "https://www.amazon.com/dp/B000?th=1&keywords=x")
        #expect(cleaned("https://www.amazon.co.uk/dp/B000?tag=x") == "https://www.amazon.co.uk/dp/B000")
    }
    @Test func googleSearchNoiseButKeepsQuery() {
        #expect(cleaned("https://www.google.com/search?q=swift&ved=1&ei=2&sxsrf=3") == "https://www.google.com/search?q=swift")
    }
    @Test func unwrapsGoogleRedirect() {
        let result = CleanLinksLogic.clean("https://www.google.com/url?sa=t&url=https%3A%2F%2Fexample.com%2Fa%3Futm_source%3Dx%26k%3D1&usg=abc")
        #expect(result.cleaned == "https://example.com/a?k=1")
        #expect(result.unwrapped)
    }
    @Test func unwrapsFacebookInstagramOutlookLinkedInYouTubeDuckDuckGo() {
        #expect(cleaned("https://l.facebook.com/l.php?u=https%3A%2F%2Fexample.com%2F&h=AT0") == "https://example.com/")
        #expect(cleaned("https://l.instagram.com/?u=https%3A%2F%2Fexample.com%2Fx&e=1") == "https://example.com/x")
        #expect(cleaned("https://eur01.safelinks.protection.outlook.com/?url=https%3A%2F%2Fexample.com%2F&data=05") == "https://example.com/")
        #expect(cleaned("https://www.linkedin.com/safety/go/?url=https%3A%2F%2Fexample.com%2F&trk=x") == "https://example.com/")
        #expect(cleaned("https://www.youtube.com/redirect?q=https%3A%2F%2Fexample.com%2F&event=video") == "https://example.com/")
        #expect(cleaned("https://duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.com%2F&rut=1") == "https://example.com/")
    }
    @Test func doesNotUnwrapWhenDestinationIsNotAWebLink() {
        let result = CleanLinksLogic.clean("https://www.google.com/url?q=javascript%3Aalert(1)")
        #expect(!result.unwrapped)
    }
    @Test func unwrapsNestedRedirects() {
        let inner = "https%3A%2F%2Fexample.com%2F"
        let middle = "https%3A%2F%2Fl.facebook.com%2Fl.php%3Fu%3D\(inner)"
        #expect(cleaned("https://www.google.com/url?q=\(middle)") == "https://example.com/")
    }
    @Test func nonLinksPassThrough() {
        let result = CleanLinksLogic.clean("just some text")
        #expect(!result.isLink && result.cleaned == "just some text" && !result.changed)
        #expect(!CleanLinksLogic.clean("ftp://example.com/?utm_x=1").isLink)
        #expect(!CleanLinksLogic.clean("https://exa mple.com").isLink)
        #expect(!CleanLinksLogic.clean("https://").isLink)
    }
    @Test func hostExtraction() {
        #expect(CleanLinksLogic.host(of: "https://User:pw@Sub.Example.com:8080/p?q#f") == "sub.example.com")
        #expect(CleanLinksLogic.host(of: "http://example.com") == "example.com")
        #expect(CleanLinksLogic.host(of: "no scheme") == nil)
    }
    @Test func queryValueDecodes() {
        #expect(CleanLinksLogic.queryValue("https://a.com/?u=a%20b+c&x=1", "u") == "a b c")
        #expect(CleanLinksLogic.queryValue("https://a.com/?x=1#u=2", "u") == nil)
        #expect(CleanLinksLogic.queryValue("https://a.com/", "u") == nil)
    }
    @Test func linesAreCleanedIndividuallyAndBlanksSkipped() {
        let results = CleanLinksLogic.clean(lines: "https://a.com/?utm_x=1\n\n  https://b.com/?k=1  \nnote\r\nhttps://c.com/?fbclid=2")
        #expect(results.map(\.cleaned) == ["https://a.com/", "https://b.com/?k=1", "note", "https://c.com/"])
        #expect(results.map(\.id) == [0, 1, 2, 3])
    }
    @Test func clipboardOnlyChangesWhenEverythingIsALinkAndSomethingChanged() {
        #expect(CleanLinksLogic.cleanedClipboard("https://a.com/?utm_x=1") == "https://a.com/")
        #expect(CleanLinksLogic.cleanedClipboard("https://a.com/?utm_x=1\nhttps://b.com/?fbclid=2") == "https://a.com/\nhttps://b.com/")
        #expect(CleanLinksLogic.cleanedClipboard("https://a.com/?k=1") == nil)
        #expect(CleanLinksLogic.cleanedClipboard("see https://a.com/?utm_x=1") == nil)
        #expect(CleanLinksLogic.cleanedClipboard("https://a.com/?utm_x=1\nhello") == nil)
        #expect(CleanLinksLogic.cleanedClipboard("") == nil)
    }
    @Test func cleanedClipboardIsStableSoMonitorDoesNotLoop() {
        let once = CleanLinksLogic.cleanedClipboard("https://a.com/?utm_x=1&k=2")
        #expect(once != nil)
        #expect(CleanLinksLogic.cleanedClipboard(once!) == nil)
    }
}

@Suite struct ClipboardCleanerTypeTests {
    @Test func rewritesOnlyPlainText() {
        #expect(ClipboardCleaner.canRewrite(types: ["public.utf8-plain-text"]))
        #expect(ClipboardCleaner.canRewrite(types: ["public.utf8-plain-text", "org.nspasteboard.source", "dyn.ah62d4rv4gu8"]))
        #expect(!ClipboardCleaner.canRewrite(types: ["public.utf8-plain-text", "public.html"]))
        #expect(!ClipboardCleaner.canRewrite(types: ["public.utf8-plain-text", "public.url"]))
    }

    @Test func skipsPrivateMarkers() {
        for marker in ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType"] {
            #expect(!ClipboardCleaner.canRewrite(types: ["public.utf8-plain-text", marker]))
        }
    }
}
