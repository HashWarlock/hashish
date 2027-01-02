// Generated from Pi 24110871cb139a4a4cfb77fcec32cc6ceb147708 by vroom-translation-pages-conformance.mjs.
// Original German page assertions, MIT, Copyright (c) 2026 Earendil Inc.
// See ../../docs/vroom/PI-LICENSE. Test only. The host supplies a signed-in page.
export async function desktop(errors) {
  const check=(ok,label)=>{if (!ok) throw Error(label || 'Unexpected German label');};
  const assert={equal:(a,b,label)=>check(a===b,label),ok:check,
    deepEqual:(a,b)=>check(JSON.stringify(a)===JSON.stringify(b),'Page errors')};
  const page={errors,user:{click:el=>el.click()}};
  const waitFor=async read=>read();
  function textOf(selector        )                         {
	return waitFor(() => {
		const found = document.querySelector(selector);
		assert.ok(found !== null, `${selector} there`);
		return found.textContent;
	});
}
		const language = '[data-preference-choice="pi.chrome.language"]';
		await waitFor(() =>
			assert.equal(document.querySelector(language)?.textContent, "SpracheBrowsersprache", "the language's row"),
		);
		assert.equal(
			document.querySelector('[data-preference-choice="pi.chrome.theme"]')?.textContent,
			"FarbschemaSystem",
			"the theme's row",
		);
		assert.ok(document.querySelector("[data-me]")?.textContent?.includes("Deine Präferenzen"), "its groups");
		await page.user.click(document.querySelector             ('[data-me-section="sign-ins"]') );
		assert.equal(await textOf('[data-sign-in-group="here"] h3'), "Dieser Browser", "this browser's sign-in");
		assert.equal(
			document.querySelector("[data-this-browser] [data-sign-in-out]")?.getAttribute("aria-label"),
			"In diesem Browser abmelden",
			"its Sign out",
		);
		assert.deepEqual(page.errors, []);
}

export async function phone({assert,openPage,owner,PHONE,context,meOver}) {
  function present(selector        )         {
	return `document.querySelector(${JSON.stringify(selector)}) !== null`;
}
		const page = await openPage({ plugins: [], as: owner, viewport: PHONE }, context);
		try {
			const { browser } = page;
			await browser.call("Page.addScriptToEvaluateOnNewDocument", {
				source: 'Object.defineProperty(Navigator.prototype, "languages", { get: () => ["de-DE"] })',
			});
			await page.open(meOver("/", "sign-ins"));
			await browser.wait(
				'document.querySelector("[data-sign-in-group=\'here\'] h3")?.textContent === "Dieser Browser"',
			);
			await page.open(meOver("/", "preferences"));
			// A choice's row: its title first, the chosen value at its end (the end's first part).
			const row = (name        ) => `document.querySelector('[data-preference-choice="${name}"]')`;
			const label = (name        ) => `${row(name)}?.firstElementChild`;
			const value = (name        ) => `${row(name)}?.lastElementChild?.firstElementChild`;
			await browser.wait(`${label("pi.chrome.theme")}?.textContent === "Farbschema"`);
			await browser.wait(
				`document.documentElement.lang === "de" && ${value("pi.chrome.language")}?.textContent === "Browsersprache"`,
			);
			// The production plugin also provides an explicit German choice, independent of device settings.
			await browser.click('[data-preference-choice="pi.chrome.language"]');
			await browser.click('[data-pick-option="de"]');
			await browser.wait(`${value("pi.chrome.language")}?.textContent === "Deutsch"`);
			await browser.call("Page.addScriptToEvaluateOnNewDocument", {
				source: 'Object.defineProperty(Navigator.prototype, "languages", { get: () => ["en-US"] })',
			});
			await page.open("/");
			// Past the intro when it plays (a key skips it): the first run's tiles.
			await browser.wait(`${present("[data-home-intro]")} || ${present("[data-home-view='skip']")}`);
			if (await browser.evaluate         (present("[data-home-intro]")))
				await browser.evaluate(`dispatchEvent(new KeyboardEvent("keydown", { key: "Escape" }))`);
			await browser.wait(
				`document.querySelector('[data-app-tile="coding"]')?.textContent.includes("Programmieren")`,
			);
			assert.deepEqual(browser.errors, []);
			assert.deepEqual(page.server.errors, []);
		} finally {
			await page.close(context);
		}
}
