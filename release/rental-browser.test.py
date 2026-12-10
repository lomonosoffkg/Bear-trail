"""Browser checks for the reconstructed RU/EN release, never live production."""
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from threading import Thread
from urllib.parse import urlsplit
import sys

from playwright.sync_api import sync_playwright, expect

WA = "https://wa.me/message/FWLP27IPSRIPC1"

def check_first_screen(page, language, label):
    if label != "mobile":
        return
    result = page.evaluate("""(language) => {
        const h = document.querySelector('.rental-hero h1');
        const status = document.querySelector('.rental-hero .rental-status');
        const links = [...document.querySelectorAll('.rental-hero .hero-actions a')];
        const word = language === 'ru' ? 'внедорожников' : 'Kyrgyzstan';
        const node = h.firstChild;
        const start = node.textContent.indexOf(word);
        const range = document.createRange();
        range.setStart(node, start);
        range.setEnd(node, start + word.length);
        return {wordRects: range.getClientRects().length,
                headingWidth: h.getBoundingClientRect().width,
                statusBottom: status.getBoundingClientRect().bottom,
                viewport: innerHeight,
                actions: links.map(a => {
                    const r = a.getBoundingClientRect();
                    return {top:r.top, bottom:r.bottom, height:r.height, left:r.left, right:r.right};
                }), width: innerWidth};
    }""", language)
    assert result["wordRects"] == 1, f"{language} heading splits a word: {result}"
    assert len(result["actions"]) == 2, result
    for rect in result["actions"]:
        assert rect["height"] >= 44 and rect["top"] >= result["statusBottom"] - 1, result
        assert rect["bottom"] <= result["viewport"] + 1, f"{language} contact below fold: {result}"
        assert rect["left"] >= 0 and rect["right"] <= result["width"] + 1, result
    print(f"PASS {language} mobile first screen: intact heading word, demo notice, both touch targets", flush=True)


def main():
    public, evidence = map(Path, sys.argv[1:])
    public = public.resolve()
    evidence.mkdir(parents=True, exist_ok=True)
    assert (public / "en/index.html").is_file()
    handler = partial(SimpleHTTPRequestHandler, directory=str(public))
    with ThreadingHTTPServer(("127.0.0.1", 0), handler) as server:
        origin = f"http://127.0.0.1:{server.server_port}"
        Thread(target=server.serve_forever, daemon=True).start()
        try:
            with sync_playwright() as pw:
                for engine, browser_type in (("chromium", pw.chromium), ("webkit", pw.webkit)):
                    with browser_type.launch() as browser:
                        for label, size in (("desktop", {"width": 1440, "height": 900}),
                                            ("mobile", {"width": 375, "height": 667})):
                            context = browser.new_context(viewport=size, device_scale_factor=1,
                                                          service_workers="block")
                            def local_only(route):
                                if urlsplit(route.request.url).netloc == urlsplit(origin).netloc:
                                    route.continue_()
                                else:
                                    route.abort()
                            context.route("**/*", local_only)
                            page = context.new_page()
                            tag = f"{engine}-{label}"
                            try:
                                response = page.goto(origin + "/", wait_until="domcontentloaded")
                                assert response and response.status == 200
                                expect(page.locator("html")).to_have_attribute("lang", "ru")
                                expect(page.locator("h1")).to_contain_text("Аренда внедорожников")
                                expect(page.locator(".rental-status").first).to_contain_text("онлайн-бронирование недоступно")
                                assert page.locator(f'a[href="{WA}"]').count() == 2
                                for lang in ("ru", "en"):
                                    expect(page.locator(f'link[rel="alternate"][hreflang="{lang}"]')).to_have_count(1)
                                expect(page.locator("#rental-questions details")).to_have_count(6)
                                page.locator("#rental-questions summary").first.click()
                                expect(page.locator("#rental-questions details").first).to_have_attribute("open", "")
                                assert page.evaluate("document.documentElement.scrollWidth <= innerWidth + 1"), "RU horizontal overflow"
                                page.evaluate("scrollTo(0, 0)")
                                check_first_screen(page, "ru", label)
                                page.screenshot(path=evidence / f"{tag}-ru.png")
                                # Test the existing calculator with its explicitly demo rates.
                                page.locator('#fleet a[onclick="choose(1)"]').click()
                                expect(page.locator("#car")).to_have_value("1")
                                page.locator("#rent button[type=submit]").click()
                                expect(page.locator("#total")).to_contain_text("KGS (demo)")
                                assert "10000" in page.locator("#total").inner_text().replace(" ", "").replace("\u00a0", "").replace("\u202f", "")
                                expect(page.locator("#notice")).to_contain_text("Заявка не отправляется")
                                assert page.locator("#route option").filter(has_text="Тосор").count() == 0
                                page.locator('.language-nav a[hreflang="en"]').click()
                                expect(page).to_have_url(origin + "/en/")
                                expect(page.locator("html")).to_have_attribute("lang", "en")
                                expect(page.locator("h1")).to_contain_text("Car rental in Bishkek")
                                expect(page.locator(".rental-status").first).to_contain_text("online booking is not yet available")
                                assert page.locator(f'a[href="{WA}"]').count() == 2
                                expect(page.locator("#rental-questions details")).to_have_count(6)
                                page.locator("#rental-questions summary").first.click()
                                expect(page.locator("#rental-questions details").first).to_have_attribute("open", "")
                                assert page.evaluate("document.documentElement.scrollWidth <= innerWidth + 1"), "EN horizontal overflow"
                                page.evaluate("scrollTo(0, 0)")
                                check_first_screen(page, "en", label)
                                page.screenshot(path=evidence / f"{tag}-en.png")
                                page.locator('a[href="/#booking"]').click()
                                expect(page).to_have_url(origin + "/#booking")
                                expect(page.locator("#rent")).to_be_visible()
                                print(f"PASS {tag}: RU/EN navigation, FAQs, contact targets, demo calculator, responsive width", flush=True)
                            except Exception:
                                page.screenshot(path=evidence / f"{tag}-failure.png")
                                raise
                            finally:
                                context.close()
                        # English content is also usable without any client JavaScript.
                        context = browser.new_context(java_script_enabled=False, service_workers="block")
                        context.route("**/*", local_only)
                        page = context.new_page()
                        page.goto(origin + "/en/")
                        expect(page.locator("h1")).to_contain_text("Car rental in Bishkek")
                        expect(page.locator("#rental-questions details")).to_have_count(6)
                        page.locator("#rental-questions summary").first.click()
                        expect(page.locator("#rental-questions details").first).to_have_attribute("open", "")
                        context.close()
                        print(f"PASS {engine}: static English content and FAQ without JavaScript", flush=True)
        finally:
            server.shutdown()

if __name__ == "__main__":
    main()
