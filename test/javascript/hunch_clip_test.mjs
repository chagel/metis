import { test } from "node:test"
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import vm from "node:vm"

const source = readFileSync(new URL("../../app/javascript/controllers/hunch_clip_controller.js", import.meta.url), "utf8")
  .replace('import { Controller } from "@hotwired/stimulus";', "class Controller {}")
  .replace("export default class", "globalThis.HunchClip = class")

const classList = () => {
  const set = new Set()
  return {
    contains: (c) => set.has(c),
    toggle: (c, force) => { const on = force ?? !set.has(c); on ? set.add(c) : set.delete(c); return on }
  }
}

function setup({ overflow = true, selection = "", focus = false } = {}) {
  const context = { window: { getSelection: () => ({ toString: () => selection }) } }
  vm.runInNewContext(source, context)
  const controller = new context.HunchClip()
  controller.element = { classList: classList(), scrollIntoView() { this.scrolled = true } }
  controller.workTarget = { scrollHeight: overflow ? 400 : 100, clientHeight: 100, classList: classList() }
  controller.toggleTarget = { hidden: true, textContent: "Show more", dataset: { more: "Show more", less: "Show less" } }
  controller.focusValue = focus
  controller.connect()
  return controller
}

const click = (onLink = false) => ({ target: { closest: (sel) => (onLink && sel === "a" ? {} : null) } })
const expanded = (c) => c.element.classList.contains("is-expanded")

test("a click on a clipped preview expands it, and Show less collapses it", () => {
  const c = setup()
  assert.equal(c.toggleTarget.hidden, false)
  c.expand(click())
  assert.ok(expanded(c))
  assert.equal(c.toggleTarget.textContent, "Show less")
  c.expand(click())
  assert.ok(expanded(c), "a second click on the body doesn't collapse it")
  c.toggle()
  assert.ok(!expanded(c))
  assert.equal(c.toggleTarget.textContent, "Show more")
})

test("a click on a link inside the body, or after selecting text, doesn't expand", () => {
  const onLink = setup()
  onLink.expand(click(true))
  assert.ok(!expanded(onLink))

  const selecting = setup({ selection: "some words" })
  selecting.expand(click())
  assert.ok(!expanded(selecting))
})

test("a short body has no toggle and nothing to expand", () => {
  const c = setup({ overflow: false })
  assert.equal(c.toggleTarget.hidden, true)
  c.expand(click())
  assert.ok(!expanded(c))
})

test("a focused card is measured collapsed, then opens expanded and scrolls into view", () => {
  const c = setup({ focus: true })
  assert.ok(expanded(c))
  assert.equal(c.toggleTarget.hidden, false)
  assert.equal(c.toggleTarget.textContent, "Show less")
  assert.ok(c.element.scrolled)
})
