const assert = require("node:assert/strict")
const fs = require("node:fs")
const path = require("node:path")
const Model = require("../Model.js")

// 1. Sanitizer checks
assert.equal(Model.clean("<img src=x>hello\nworld", 32), "img src=xhelloworld")
assert.equal(Model.clean("abcdefghij", 5), "abcde")

// 2. Malformed input returns null (so Panel keeps last-good state)
assert.equal(Model.parseSnapshot(""), null)
assert.equal(Model.parseSnapshot("{bad json"), null)
assert.equal(Model.parseSnapshot("{}"), null)

// 3. Valid snapshot parsing + CLD RMB calculation
const sample = JSON.stringify({
  updated_at: "12:30",
  jkm: { price: 20.255, change_pct: -2.15, source: "Yahoo" },
  cld: { price: 20.158, change_pct: -2.44, as_of: "2026-12-16", source: "SHPGX" },
  henry: { price: 3.962, change_pct: -0.23, source: "Yahoo" },
  ttf: { price: 66.965, change_pct: -10.31, source: "Yahoo" },
  wti: { price: 79.68, change_pct: 3.21, source: "Yahoo" },
  brent: { price: 86.08, change_pct: 1.55, source: "Yahoo" },
  cny: { price: 6.7021, change_pct: 0.36, source: "Yahoo" }
})

const parsed = Model.parseSnapshot(sample)
assert.ok(parsed && parsed.ok)
assert.equal(parsed.jkm.priceText, "20.255")
assert.equal(parsed.cld.priceText, "20.158")
assert.equal(parsed.cldRmb.priceText, String(Math.round(20.158 * 6.7021 * 51.5)))
assert.equal(parsed.gasRows.length, 5)
assert.equal(parsed.oilRows.length, 3)

// 4. Pill & tooltip formatting
assert.equal(Model.pillText(parsed, false, false, false), "LNG: 20.255 USD/MMBtu")
assert.equal(Model.pillText(parsed, true, false, false), "LNG 20.25")
assert.equal(Model.pillText(parsed, false, true, false), "20.3")
assert.equal(Model.pillText(Model.emptyState(), false, false, true), "LNG: …")
assert.ok(Model.tooltipText(parsed, false).includes("JKM: 20.255 USD/MMBtu"))

// 5. Omarchy 4.5/4.6+ contract checks
const rootDir = path.resolve(__dirname, "..")
const manifest = JSON.parse(fs.readFileSync(path.join(rootDir, "manifest.json"), "utf8"))
assert.equal(manifest.schemaVersion, 1)
assert.ok(!manifest.id.startsWith("omarchy."))
assert.deepEqual(manifest.kinds, ["bar-widget"])
assert.ok(fs.existsSync(path.join(rootDir, manifest.entryPoints.barWidget)))

for (const qmlFile of ["BarWidget.qml", "Panel.qml"]) {
  const src = fs.readFileSync(path.join(rootDir, qmlFile), "utf8")
  // No unqualified Color.<token> (Qt 6.12 safety)
  assert.equal(/(?<![.\w])Color\./.test(src), false, `${qmlFile} contains unqualified Color.`)
}

console.log("ALL MODEL AND CONTRACT TESTS PASSED")
