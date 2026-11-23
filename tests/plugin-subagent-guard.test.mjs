import assert from "node:assert/strict"
import { readFile } from "node:fs/promises"
import { stripTypeScriptTypes } from "node:module"
import test from "node:test"
import vm from "node:vm"

// Run the plugin without a live opencode service. The decision is exported as a
// plain function so the age arithmetic is checked directly; the hook test only
// pins the wiring around it.
const load = async (path) => {
    const source = await readFile(new URL(path, import.meta.url), "utf8")
    const exported = [
        ...source.matchAll(/^export\s+(?:async\s+)?(?:const|let|function|class)\s+([A-Za-z_$][\w$]*)/gm),
    ].map((match) => match[1])
    const code =
        stripTypeScriptTypes(source)
            .replace(/^import .*$/gm, "")
            .replace(/export default /g, "globalThis.plugin = ")
            .replace(/^export /gm, "") + `\n;globalThis.exports = { ${exported.join(", ")} };\n`
    const scope = vm.createContext({ Plugin: { define: (value) => value } })
    vm.runInContext(code, scope)
    return { ...scope.exports, plugin: scope.plugin }
}

const fixture = async ({ info } = {}) => {
    let beforeHook
    let disposed = 0
    let reads = 0
    const scope = await load("../config/opencode/plugins/subagent-guard/index.ts")
    const cleanup = await scope.plugin.setup({
        tool: {
            hook: async (name, callback) => {
                if (name === "execute.before") beforeHook = callback
                return { dispose: async () => { disposed++ } }
            },
        },
        session: {
            get: async ({ sessionID }) => {
                reads++
                if (info === undefined) throw new Error("no such session")
                return info(sessionID)
            },
        },
    })
    return {
        scope,
        cleanup,
        disposed: () => disposed,
        reads: () => reads,
        // Attempt the next call and report what the guard said: nothing when the
        // call may run, or the refusal's text when it was stopped.
        async call(event) {
            try {
                await beforeHook(event)
                return []
            } catch (error) {
                return [{ text: error.message }]
            }
        },
    }
}

const NOW = 1_700_000_000_000
const idle = (at) => ({ time: { created: at, updated: at, idle: at } })

test("A child idle within the limit is still worth resuming", async () => {
    const { staleAge, MAX_IDLE_MS } = await load("../config/opencode/plugins/subagent-guard/index.ts")
    assert.equal(staleAge(idle(NOW - 60_000), NOW), undefined)
    assert.equal(staleAge(idle(NOW - MAX_IDLE_MS), NOW), undefined)
})

test("A child past the idle limit reports how old it is", async () => {
    const { staleAge, MAX_IDLE_MS } = await load("../config/opencode/plugins/subagent-guard/index.ts")
    const age = staleAge(idle(NOW - 2 * 60 * 60 * 1000), NOW)
    assert.equal(age, 2 * 60 * 60 * 1000)
    assert.ok(age > MAX_IDLE_MS)
})

test("A running child is joined, not treated as a stale replay", async () => {
    const { staleAge } = await load("../config/opencode/plugins/subagent-guard/index.ts")
    assert.equal(staleAge({ time: { idle: NOW - 2 * 60 * 60 * 1000, busy: NOW - 60_000 } }, NOW), undefined)
    assert.equal(staleAge({ time: { busy: NOW - 60_000 } }, NOW), undefined)
})

test("A session with no usable clock is left to the tool", async () => {
    const { staleAge } = await load("../config/opencode/plugins/subagent-guard/index.ts")
    assert.equal(staleAge({}, NOW), undefined)
    assert.equal(staleAge({ time: {} }, NOW), undefined)
})

test("Only a subagent resume is inspected", async () => {
    const f = await fixture({ info: () => idle(Date.now() - 2 * 60 * 60 * 1000) })
    assert.deepEqual(await f.call({ tool: "read", input: { sessionID: "ses_old" } }), [])
    assert.deepEqual(await f.call({ tool: "subagent", input: {} }), [])
    assert.deepEqual(await f.call({ tool: "subagent", input: { sessionID: "" } }), [])
    assert.equal(f.reads(), 0, "a call without a sessionID is never looked up")
    await f.cleanup()
})

test("A stale resume is refused with the age and the way forward", async () => {
    const f = await fixture({ info: () => idle(Date.now() - 2 * 60 * 60 * 1000) })
    const refusal = await f.call({ tool: "subagent", input: { sessionID: "ses_old" } })
    assert.equal(refusal.length, 1)
    assert.match(refusal[0].text, /did not run this call/)
    assert.match(refusal[0].text, /idle for 2h/)
    assert.match(refusal[0].text, /30m limit/)
    assert.match(refusal[0].text, /Start a new subagent/)
    await f.cleanup()
})

test("A fresh resume is allowed", async () => {
    const f = await fixture({ info: () => idle(Date.now() - 60_000) })
    assert.deepEqual(await f.call({ tool: "subagent", input: { sessionID: "ses_fresh" } }), [])
    await f.cleanup()
})

test("A session the guard cannot read is left to the tool", async () => {
    const f = await fixture()
    assert.deepEqual(await f.call({ tool: "subagent", input: { sessionID: "ses_missing" } }), [])
    await f.cleanup()
})

test("The hook is released on unload", async () => {
    const f = await fixture({ info: () => idle(Date.now()) })
    await f.cleanup()
    assert.equal(f.disposed(), 1)
})
