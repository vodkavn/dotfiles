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

const fixture = async ({ info, messages } = {}) => {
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
            context: async ({ sessionID }) => {
                if (messages === undefined) throw new Error("no such context")
                return messages(sessionID)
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

const step = (total) => ({
    type: "assistant",
    tokens: { input: total - 3000, output: 1000, reasoning: 500, cache: { read: 1000, write: 500 } },
})

test("Context size is the last measured step, against the limit", async () => {
    const { oversize, MAX_CONTEXT_TOKENS } = await load("../config/opencode/plugins/subagent-guard/index.ts")
    assert.equal(MAX_CONTEXT_TOKENS, 400_000)
    assert.equal(oversize([step(MAX_CONTEXT_TOKENS)]), undefined)
    assert.equal(oversize([step(MAX_CONTEXT_TOKENS + 1)]), MAX_CONTEXT_TOKENS + 1)
    // Only the latest step counts: an earlier large one was since compacted away.
    assert.equal(oversize([step(900_000), step(50_000), { type: "user" }]), undefined)
    assert.equal(oversize([{ type: "user" }, { type: "assistant" }]), undefined)
    assert.equal(oversize(undefined), undefined)
})

test("An oversize child is refused with its size and the way forward", async () => {
    const f = await fixture({ info: () => idle(Date.now() - 60_000), messages: () => [step(450_000)] })
    const refusal = await f.call({ tool: "subagent", input: { sessionID: "ses_big" } })
    assert.equal(refusal.length, 1)
    assert.match(refusal[0].text, /did not run this call/)
    assert.match(refusal[0].text, /450k tokens/)
    assert.match(refusal[0].text, /400k limit/)
    assert.match(refusal[0].text, /Start a new subagent/)
    await f.cleanup()
})

test("A small child, a running child, and an unreadable context are allowed", async () => {
    const small = await fixture({ info: () => idle(Date.now() - 60_000), messages: () => [step(50_000)] })
    assert.deepEqual(await small.call({ tool: "subagent", input: { sessionID: "ses_small" } }), [])
    await small.cleanup()

    const busy = { time: { idle: Date.now() - 60_000, busy: Date.now() } }
    const live = await fixture({ info: () => busy, messages: () => [step(450_000)] })
    assert.deepEqual(await live.call({ tool: "subagent", input: { sessionID: "ses_live" } }), [])
    await live.cleanup()

    const blind = await fixture({ info: () => idle(Date.now() - 60_000) })
    assert.deepEqual(await blind.call({ tool: "subagent", input: { sessionID: "ses_blind" } }), [])
    await blind.cleanup()
})

test("The hook is released on unload", async () => {
    const f = await fixture({ info: () => idle(Date.now()) })
    await f.cleanup()
    assert.equal(f.disposed(), 1)
})
