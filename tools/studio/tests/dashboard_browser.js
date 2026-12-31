// Usage: node dashboard_browser.js <page.html> <expected needle angle in degrees> [text the task view must show]
// Samples the rendered needle on every frame from the first one, and checks all views for overflow.
const { chromium } = require("playwright");

const VIEWS = ["overview", "screenshots", "tasks", "agents", "tests", "cars", "issues", "history"];
const [file, expected] = [process.argv[2], Number(process.argv[3])];

function sample() {
	window.angles = [];
	const frame = () => {
		const line = document.querySelector(".needle line");
		if (line) {
			const m = line.getScreenCTM(), p = n => new DOMPoint(line[`x${n}`].baseVal.value, line[`y${n}`].baseVal.value).matrixTransform(m);
			const tail = p(1), tip = p(2);
			window.angles.push(Math.atan2(tip.x - tail.x, tail.y - tip.y) * 180 / Math.PI);
		}
		requestAnimationFrame(frame);
	};
	requestAnimationFrame(frame);
}

(async () => {
	const browser = await chromium.launch(), problems = [];
	const url = "file://" + file;
	for (const reducedMotion of ["no-preference", "reduce"]) {
		const page = await browser.newPage({ viewport: { width: 390, height: 844 }, reducedMotion });
		await page.addInitScript(sample);
		await page.goto(url);
		await page.waitForTimeout(1500);
		const angles = await page.evaluate(() => window.angles);
		const worst = Math.max(...angles.map(a => Math.abs(((a - expected + 540) % 360) - 180)));
		if (angles.length < 10) problems.push(`${reducedMotion}: only ${angles.length} frames sampled`);
		if (!(worst < 0.1)) problems.push(`${reducedMotion}: needle is up to ${worst.toFixed(1)} degrees off, expected ${expected}`);
		await page.close();
	}
	for (const [width, height] of [[360, 740], [390, 844], [820, 1180], [1440, 900]]) {
		const page = await browser.newPage({ viewport: { width, height } });
		page.on("pageerror", e => problems.push(`${width}: ${e.message}`));
		page.on("console", m => m.type() === "error" && problems.push(`${width}: ${m.text()}`));
		for (const view of VIEWS) {
			await page.goto(`${url}#${view}`);
			await page.reload();
			problems.push(...await page.evaluate(() => {
				document.querySelectorAll("details").forEach(d => { d.open = true; });
				return new Promise(done => setTimeout(() => {
					const found = [], wide = document.documentElement.scrollWidth - innerWidth;
					if (wide > 0) found.push(`page is ${wide} px too wide`);
					for (const el of document.querySelectorAll("button, summary, select, input, .status, .num")) {
						const box = el.getBoundingClientRect(), name = `${el.tagName} "${el.textContent.trim().slice(0, 40)}"`;
						if (!box.width) continue;
						if (el.tagName !== "SELECT" && el.scrollWidth > el.clientWidth + 1 && el.clientWidth) found.push(`text overflows in ${name}`);
						if (box.right > innerWidth + 1) found.push(`${name} leaves the screen`);
						if (/BUTTON|SUMMARY|SELECT|INPUT/.test(el.tagName) && (box.height < 43.9 || box.width < 43.9)) found.push(`${name} is smaller than 44 px`);
					}
					const labels = [...document.querySelectorAll("nav button")].map(b => { const r = document.createRange(); r.selectNodeContents(b); return r.getBoundingClientRect(); });
					labels.forEach((box, i) => { if (i && box.top < labels[i - 1].bottom && box.left - labels[i - 1].right < 5) found.push(`navigation labels ${i} and ${i + 1} touch`); });
					done(found.slice(0, 5));
				}, 60));
			}).then(list => list.map(p => `${width} ${view}: ${p}`)));
		}
		await page.close();
	}
	if (process.argv[4]) {
		const page = await browser.newPage();
		await page.goto(`${url}#tasks`);
		if (!(await page.textContent("main")).includes(process.argv[4])) problems.push(`task view does not show "${process.argv[4]}"`);
	}
	await browser.close();
	for (const p of problems) console.log(p);
	process.exit(problems.length ? 1 : 0);
})().catch(error => { console.log(error); process.exit(1); });
