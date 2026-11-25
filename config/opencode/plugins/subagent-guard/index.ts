import { Plugin } from "@opencode/plugin"

// Stale-subagent guard: refuses to resume a child session that has been idle
// too long, or whose context has grown too large.
//
// ---- Limits: tune these two constants --------------------------------------
//
// How long a child may sit idle before resuming it is refused. Long enough to
// cover a normal delegation round trip, short enough that a child from an
// earlier task is not revived. Lower it if a provider's cache lifetime turns
// out to be shorter.
export const MAX_IDLE_MS = 30 * 60 * 1000

// How many tokens a child's context may hold before resuming it is refused.
// Measured as the last model step's total (input + output + reasoning + cache),
// i.e. the context the model last saw, not the session's cumulative spend.
export const MAX_CONTEXT_TOKENS = 400_000
//
// ----------------------------------------------------------------------------
//
// Why this exists. The `subagent` tool accepts a `sessionID` to continue a
// child conversation, and reuse is usually right: the child already holds the
// work it was asked to do, and a warm provider cache makes the replay cheap.
// Past the provider's cache lifetime it is not cheap -- the whole child
// transcript is billed again, which is the burst this guard removes. The model
// cannot see that age from the tool's input, so a guideline alone cannot stop
// it; this hook can.
//
// The refusal is a thrown error from `execute.before`, the same route
// tool-guard takes. It becomes a tool result at the end of the transcript, so
// the request prefix is untouched and the prompt cache survives.
//
// A large context is refused for the same reason from the other side: even with
// a warm cache, every resumed turn re-reads the whole of it, and a child that
// big is better replaced by a fresh one given a short brief.
//
// What this does NOT do:
//
//   - decide whether the child is still relevant to the current task. Age and
//     size are the only signals available here; a small fresh child from an
//     unrelated task is allowed.
//   - block a running child. Continuing one joins its current run, which
//     reuses a warm cache and is exactly what the user asked to keep.
//   - block a session it cannot read. A lookup failure is left to the tool,
//     because a guard that fails closed would break subagents whenever the
//     session store hiccups.

const record = (value: unknown): Record<string, unknown> =>
    value !== null && typeof value === "object" ? (value as Record<string, unknown>) : {}

const clock = (value: unknown): number =>
    typeof value === "number" && Number.isFinite(value) && value > 0 ? value : 0

// `busy` is the start of the current execution and `idle` the end of the last
// completed one, so a busy later than idle means the child is running and a
// resume would join it rather than replay it.
const running = (info: unknown): boolean => {
    const time = record(record(info).time)
    return clock(time.busy) > clock(time.idle)
}

const tokenCount = (value: unknown): number =>
    typeof value === "number" && Number.isFinite(value) && value > 0 ? value : 0

// The context size of a child, when it is past the limit: the token total of
// its last model step, from the messages that are still in its context (a
// compaction drops the older ones). A child with no measured step has no size
// to judge and is allowed.
//
// Exported for testing; opencode only reads the default export.
export const oversize = (messages: unknown): number | undefined => {
    const list = Array.isArray(messages) ? messages : []
    const step = list.findLast((message) => {
        const item = record(message)
        return item.type === "assistant" && item.tokens !== undefined
    })
    const tokens = record(record(step).tokens)
    const cache = record(tokens.cache)
    const total =
        tokenCount(tokens.input) +
        tokenCount(tokens.output) +
        tokenCount(tokens.reasoning) +
        tokenCount(cache.read) +
        tokenCount(cache.write)
    return total > MAX_CONTEXT_TOKENS ? total : undefined
}

// The idle time of a resumed child, when it is past the limit.
//
// Freshness falls back through
// idle, updated, and created so a session that never went idle is still judged
// by its last recorded activity rather than blocked on a missing field.
//
// Exported for testing; opencode only reads the default export.
export const staleAge = (info: unknown, now: number): number | undefined => {
    if (running(info)) return undefined

    const time = record(record(info).time)
    const idle = clock(time.idle)
    const last = idle || clock(time.updated) || clock(time.created)
    if (last === 0) return undefined

    const age = now - last
    return age > MAX_IDLE_MS ? age : undefined
}

const duration = (milliseconds: number): string => {
    // Round up: one second past the limit must not read as exactly the limit.
    const minutes = Math.max(1, Math.ceil(milliseconds / 60_000))
    if (minutes < 60) return `${minutes}m`
    const hours = Math.floor(minutes / 60)
    const rest = minutes % 60
    return rest === 0 ? `${hours}h` : `${hours}h ${rest}m`
}

const kilo = (count: number): string => `${Math.round(count / 1000)}k`

export default Plugin.define({
    id: "dotfiles.subagent-guard",
    async setup(ctx) {
        const hook = await ctx.tool.hook("execute.before", async (event) => {
            if (event.tool !== "subagent") return

            const sessionID = record(event.input).sessionID
            if (typeof sessionID !== "string" || sessionID === "") return

            let info: unknown
            try {
                info = await ctx.session.get({ sessionID })
            } catch {
                return
            }

            const age = staleAge(info, Date.now())

            // Says the call did not run, so the refusal is not read as the
            // subagent tool itself failing.
            if (age !== undefined) {
                throw new Error(
                    `subagent-guard did not run this call.\n\n` +
                        `That child session has been idle for ${duration(age)}, past the ${duration(MAX_IDLE_MS)} limit. ` +
                        `Resuming it re-sends its whole conversation, which is a cache miss once the provider's cache has expired. ` +
                        `Start a new subagent for this task and give it the context it needs.`,
                )
            }

            // A running child is joined, never refused for its size.
            if (running(info)) return

            let messages: unknown
            try {
                messages = await ctx.session.context({ sessionID })
            } catch {
                return
            }

            const size = oversize(messages)
            if (size === undefined) return

            throw new Error(
                `subagent-guard did not run this call.\n\n` +
                    `That child session holds ${kilo(size)} tokens of context, past the ${kilo(MAX_CONTEXT_TOKENS)} limit. ` +
                    `Resuming it re-reads all of that on every turn. ` +
                    `Start a new subagent for this task and give it a short brief instead.`,
            )
        })

        return async () => {
            await hook.dispose()
        }
    },
})
