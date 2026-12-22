#!/usr/bin/env node
// Stands in for the user's browser in the app's sign-in. Copied beside run.mjs.
import { chromium, expect } from "playwright/test";

const [, , url, press = "allow"] = process.argv;
const browser = await chromium.launch({ executablePath: "/opt/pw-browsers/chromium" });
try {
	const page = await browser.newPage();
	await page.goto(url);
	await page.getByRole("button", { name: "Sign in", exact: true }).click();
	if (press === "back") {
		await page.getByRole("link", { name: "Back to the app", exact: true }).click();
	} else {
		await expect(page.getByTestId("app-sign-in-name")).toHaveText("Cerea core test");
		await page.getByRole("button", { name: press === "cancel" ? "Cancel" : "Allow", exact: true }).click();
	}
	await expect(page.getByText("You can close this window and return to the app.")).toBeVisible();
	console.log(`drive: pressed ${press}, the app's listener answered`);
} finally {
	await browser.close();
}
