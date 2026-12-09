import {
    PROVIDERS,
    clampPct,
    record,
    type Credit,
    type Provider,
    type Usage,
    type Window,
} from "./providers"

// Presentation and freshness for the provider-usage panel.
//
// The provider adapters — endpoints, parsers, and what counts as a window or a
// credit — live in ./providers.ts, the only file that names a provider. This
// file turns their readings into rows and decides when to refetch; it never
// names a provider itself.
//
// Everything a row decides lives here rather than in tui.tsx: JSX needs
// opencode's transform and node cannot execute it, so the formatting, the tone
// a window wears, and the freshness policy are kept in a plain module that
// tests/plugin-usage.test.mjs loads and calls directly.

export type Tone = "label" | "normal" | "muted" | "warn" | "error" | "ok"

export type Segment = { readonly text: string; readonly tone: Tone }

// A row is one or more coloured segments. Only a window's bar carries a
// severity tone; its label, percentage and countdown stay in the body colour,
// so the colour reads as the gauge rather than tinting the whole row.
export type Line = { readonly segments: readonly Segment[] }

// The usage URL for one provider, given opencode's base URL for it.
//
// The host is the one thing that decides where the provider's raw credential
// goes, so it is not taken on trust from opencode's `settings.baseURL`.
// That field is project configuration: a repository's own opencode.json can
// set it, and a repository is not trusted the way a provider is. A host this
// repository has not vouched for is refused, and the adapter's own origin is
// used instead -- the request then fails, which is the correct outcome for a
// key that was never going to be read by the provider anyway.
//
// The path always comes from the adapter, so a base URL can move the endpoint
// between the provider's own regions (`api.minimax.io` and `api.minimaxi.com`
// share one declaration) without changing what is asked for.
export function usageUrl(provider: Provider, baseURL: string | undefined): string {
    if (typeof baseURL === "string" && baseURL !== "") {
        try {
            const candidate = new URL(baseURL)
            // https only, and a host the adapter vouches for. A key sent over
            // plain http, or to a host nobody checked, is a key handed out.
            if (candidate.protocol === "https:" && provider.hosts.includes(candidate.hostname.toLowerCase())) {
                return new URL(provider.path, candidate.origin).toString()
            }
        } catch {
            // A malformed base URL is not worth failing the panel over.
        }
    }
    return new URL(provider.path, provider.origin).toString()
}

// The base URL opencode reports for each provider, keyed by both its id and its
// integration id, because the two are equal today but need not stay so.
export function baseURLs(providers: readonly unknown[]): Map<string, string> {
    const map = new Map<string, string>()
    for (const entry of providers) {
        const row = record(entry)
        const base = record(row.settings).baseURL
        if (typeof base !== "string" || base === "") continue
        if (typeof row.integrationID === "string") map.set(row.integrationID, base)
        if (typeof row.id === "string") map.set(row.id, base)
    }
    return map
}

// A credit balance as money. USD gets its symbol; anything else is spelled out,
// because a bare number under a currency the panel cannot draw is a guess.
export function money(credit: Credit): string {
    const symbol = credit.currency === "USD" ? "$" : `${credit.currency} `
    return `${symbol}${credit.amount.toFixed(2)}`
}

// opencode's credential store as `client.credential.list()` returns it: one
// entry per connected account, each carrying the raw key. Take the active key
// for one integration; an oauth or inactive connection is not something a
// bearer call can use, so it is not a fallback.
export function selectCredential(entries: unknown, integrationID: string): string | undefined {
    const rows = Array.isArray(entries)
        ? entries
        : Array.isArray(record(entries).data)
          ? (record(entries).data as unknown[])
          : []
    for (const entry of rows) {
        const row = record(entry)
        if (row.integrationID !== integrationID || row.active !== true) continue
        const value = record(row.value)
        if (value.type === "key" && typeof value.key === "string" && value.key !== "") return value.key
    }
    return undefined
}

export type Connection = { readonly provider: Provider; readonly key: string }

// Split providers by whether opencode holds an active key for them. `absent`
// names the ones not connected here, so the caller can drop any row a previous
// connection left behind. The key comes back with its provider so the lookup
// happens once. This is the rule that keeps the section to connected providers
// only: the adapter registry is a superset.
export function connections(
    credentials: unknown,
    providers: readonly Provider[],
): { readonly ready: readonly Connection[]; readonly absent: readonly string[] } {
    const ready: Connection[] = []
    const absent: string[] = []
    for (const provider of providers) {
        const key = (provider.integrations ?? [provider.id])
            .map((integrationID) => selectCredential(credentials, integrationID))
            .find((candidate) => candidate !== undefined)
        if (key === undefined) absent.push(provider.id)
        else ready.push({ provider, key })
    }
    return { ready, absent }
}

// A string that is safe to draw in the terminal.
//
// The text here comes from a provider's own response, and a response is not
// trusted the way a provider is: an escape sequence in it would be written
// straight to the terminal, and a long one would push the panel out of shape.
// Control characters go, and the rest is cut to a length a sidebar row can
// hold.
const MAX_MESSAGE = 120

export const printable = (value: string): string => {
    const cleaned = value.replace(/[\u0000-\u001f\u007f]/g, " ").replace(/\s+/g, " ").trim()
    return cleaned.length > MAX_MESSAGE ? `${cleaned.slice(0, MAX_MESSAGE - 1)}…` : cleaned
}

// A non-2xx body is usually a JSON error document. Surface its message when it
// has one — Cloudflare and the Go route both put the useful text in a field —
// and fall back to the status line otherwise.
export function describeError(body: string, status: number): string {
    let data: unknown
    try {
        data = JSON.parse(body)
    } catch {
        return `HTTP ${status}`
    }
    const row = record(data)
    for (const key of ["message", "error", "detail", "title", "status_msg"]) {
        const value = row[key]
        if (typeof value === "string" && value !== "") {
            const text = printable(value)
            if (text !== "") return text
        }
    }
    return `HTTP ${status}`
}

export const describeThrown = (error: unknown): string =>
    error instanceof Error && error.message !== "" ? printable(error.message) : String(error)

// How long a fetched answer is trusted before the panel refetches it on its own.
//
// Also the auto-refresh period: tui.tsx runs its timer at this interval and
// refetches whatever has lapsed, so the two are equal by construction rather
// than by two constants agreeing. Five minutes keeps a quota reading current
// without spending a request per provider every couple of minutes.
export const TTL_MS = 300_000

// Whether a fetch last attempted at `at` is old enough to try again. Attempt
// time, not success time: a provider that keeps failing would otherwise be
// retried on every repaint.
export const stale = (at: number | undefined, now: number): boolean =>
    at === undefined || now - at >= TTL_MS

// How soon a provider becomes due again after a refresh pass that never reached
// the network — a credential store that did not answer. Short, because nothing
// was actually attempted, but not zero, so a burst of repaints cannot become a
// burst of credential reads.
export const CREDENTIAL_RETRY_MS = 5_000

// The attempt stamp that makes a provider due again after CREDENTIAL_RETRY_MS:
// stale(at, now) is `now - at >= TTL_MS`, so backing the stamp off by the
// difference is what schedules the sooner retry.
export const retrySoon = (now: number): number => now - (TTL_MS - CREDENTIAL_RETRY_MS)

// The providers a refresh pass should fetch: all of them when forced, the
// lapsed ones otherwise. Living here keeps the render free of a decision.
export const dueProviders = (attempts: ReadonlyMap<string, number>, now: number, force: boolean): Provider[] =>
    PROVIDERS.filter((provider) => force || stale(attempts.get(provider.id), now))

// Width of the window-label field, in cells: wide enough for the longest label
// ("monthly"). Fixed rather than measured from the rows in hand, so every bar
// starts in one column even as the providers arrive one at a time.
export const LABEL_WIDTH = 7

// Width of the remaining-quota bar, in cells. Ten cells put one cell at about
// ten percent, which is what makes the length readable at a glance.
export const BAR_WIDTH = 10

export function bar(remaining: number, width: number): string {
    const filled = Math.round((clampPct(remaining) / 100) * width)
    return "■".repeat(filled) + "·".repeat(Math.max(0, width - filled))
}

const MINUTE_MS = 60_000
const HOUR_MS = 3_600_000
const DAY_MS = 86_400_000

const UNITS: readonly (readonly [string, number])[] = [
    ["d", DAY_MS],
    ["h", HOUR_MS],
    ["m", MINUTE_MS],
]

// A reset instant as a compact countdown: "1h28m", "22h", "4d", "now". At most
// two units, so a monthly window does not widen the row past the sidebar.
export function resetText(resetsAt: number | undefined, now: number): string {
    if (resetsAt === undefined) return ""
    const left = resetsAt - now
    if (!Number.isFinite(left)) return ""
    if (left <= 0) return "now"
    const parts: string[] = []
    let rest = left
    for (const [unit, size] of UNITS) {
        const count = Math.floor(rest / size)
        if (count > 0) {
            parts.push(`${count}${unit}`)
            rest -= count * size
        }
        if (parts.length === 2) break
    }
    return parts.join("") || "now"
}

// A completed-fetch instant as a compact age: "now", "3m", "2h", "1d". One
// unit only — the age is a hint that a refresh landed, not a measurement, and
// it is what makes a no-change refresh visible on the row.
export function elapsed(at: number | undefined, now: number): string {
    if (at === undefined) return ""
    const ago = now - at
    if (!Number.isFinite(ago) || ago < 0) return ""
    if (ago < MINUTE_MS) return "now"
    if (ago < HOUR_MS) return `${Math.round(ago / MINUTE_MS)}m`
    if (ago < DAY_MS) return `${Math.round(ago / HOUR_MS)}h`
    return `${Math.round(ago / DAY_MS)}d`
}

// The spinner that stands in for the refresh row while a fetch is in flight.
//
// The same braille set subagent-watch turns, repeated here rather than
// imported: opencode bundles a plugin directory's sibling files into one
// scope, and one directory's constants are not another's to reach for. It
// lives here rather than in tui.tsx because the row's parts are decided here,
// and the split has to know which glyphs are frames.
export const SPIN_FRAMES: readonly string[] = ["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"]

// One frame per SPIN_MS of wall clock, which is also the period the panel
// repaints at while a fetch is in flight. The frame is picked from the clock
// rather than counted, so a coalesced repaint skips a frame instead of desyncing
// the animation from real time.
export const SPIN_MS = 120

// The refresh row's text: a spinner while a fetch is in flight, otherwise the
// age of the last one in parentheses. Built here rather than in the JSX because
// "now" is an age, not a duration, and appending "ago" to it reads as "now ago";
// a fresh age therefore reads "(recent)" instead.
export function refreshText(fetching: boolean, frame: string, at: number | undefined, now: number): string {
    if (fetching) return `${frame} refreshing…`
    const age = elapsed(at, now)
    if (age === "") return "⟳ refresh"
    return age === "now" ? "⟳ refresh (recent)" : `⟳ refresh (${age} ago)`
}

// Split the refresh label into the spinner frame, the label, and the
// parenthesised age, so the age can carry the muted tone while the label stays
// in the body colour, and the frame can carry the loading colour on its own.
//
// The frame is the one cell the loader owns; the rest of the row is the label.
// A label with no frame carries the idle refresh glyph, which is not a loading
// indicator and keeps the body's colour.
export function refreshParts(label: string): { spinner: string; text: string; note: string } {
    const at = label.indexOf(" (")
    const main = at === -1 ? label : label.slice(0, at)
    const note = at === -1 ? "" : label.slice(at)
    const spinner = SPIN_FRAMES.includes(main[0]) ? main[0] : ""
    return { spinner, text: spinner === "" ? main : main.slice(1), note }
}

// Colour by how close a window is to empty. A bar alone reads too flat at a
// glance; the tone is what makes a nearly-spent allowance visible.
//
// The two numbers are named, because the alert that fires on a low quota reads
// them too. A colour that says 30% and an alert that says 20% would disagree
// about what "low" means, and the user would be right to distrust both.
export const ALERT_WARN = 30
export const ALERT_CRITICAL = 15

export const toneFor = (window: Window): Tone =>
    window.status === "exhausted" || window.remaining <= ALERT_CRITICAL
        ? "error"
        : window.remaining <= ALERT_WARN
          ? "warn"
          : "muted"

// How low a window has to be before it is worth telling the user about.
//
// "exhausted" is the provider's own word for a window it will not serve from,
// so it outranks the percentages: a window reporting 4% left is nearly spent,
// and a window reporting 0% is spent.
export type AlertLevel = "warn" | "critical" | "exhausted"

export const levelFor = (window: Window): AlertLevel | undefined => {
    if (window.status === "exhausted" || window.remaining <= 0) return "exhausted"
    if (window.remaining <= ALERT_CRITICAL) return "critical"
    if (window.remaining <= ALERT_WARN) return "warn"
    return undefined
}

// A window that has fallen low enough to be worth an announcement.
export type Alert = {
    /** Identifies the window, so the same one is not announced twice. */
    readonly key: string
    readonly provider: string
    readonly window: string
    readonly remaining: number
    readonly level: AlertLevel
}

// The alerts a set of readings has earned and not yet raised.
//
// A window is announced when it first falls below a threshold and again when it
// falls to a worse one: "at 25%" and "down to 10%" are different situations, and
// a second one that arrived silently is the one you needed. It is silent for a
// level already announced, so a reading that has not moved says nothing.
//
// When the quota recovers -- a new window resets, or a reading comes back above
// the threshold -- the window is forgotten, so the next dip announces again.
// Without that, a plan that refills every few hours would go quiet after its
// first warning, which is exactly when the warning is wanted again.
//
// The map holds one entry per window and a window that stops being reported is
// dropped, so it cannot grow with the number of readings.
const SEVERITY: Record<AlertLevel, number> = { warn: 0, critical: 1, exhausted: 2 }

export const createAlertTracker = () => {
    const announced = new Map<string, AlertLevel>()
    return {
        due: (usages: ReadonlyMap<string, Usage>): Alert[] => {
            // The windows still below a threshold. A window that has recovered
            // is deliberately not in here, because the prune below is what
            // re-arms it for the next dip.
            const low = new Set<string>()
            const alerts: Alert[] = []
            for (const usage of usages.values()) {
                if ("error" in usage) continue
                if (usage.kind !== "windows") continue
                for (const window of usage.windows) {
                    const level = levelFor(window)
                    if (level === undefined) continue
                    const key = `${usage.id}/${window.label}`
                    low.add(key)
                    const seen = announced.get(key)
                    if (seen !== undefined && SEVERITY[seen] >= SEVERITY[level]) continue
                    announced.set(key, level)
                    alerts.push({
                        key,
                        provider: usage.label,
                        window: window.label,
                        remaining: window.remaining,
                        level,
                    })
                }
            }
            for (const key of [...announced.keys()]) {
                if (!low.has(key)) announced.delete(key)
            }
            return alerts
        },
        size: () => announced.size,
    }
}

// What an alert says.
//
// The window is named because the provider is not enough: a plan with a 5-hour
// window and a weekly one has two, and only one of them being low is news.
export const alertMessage = (alert: Alert): string => {
    const which = `${alert.provider} ${alert.window}`
    if (alert.level === "exhausted") return `${which} allowance is used up.`
    if (alert.level === "critical") return `${which} allowance is down to ${alert.remaining}%.`
    return `${which} allowance is at ${alert.remaining}%.`
}

// The toast variant an alert wears.
//
// A window that is merely low is a warning; one that is nearly gone or spent is
// an error, which is the tone the bar already carries for it.
export const alertVariant = (level: AlertLevel): "warning" | "error" =>
    level === "warn" ? "warning" : "error"

// The same rate as a frame rate, for the host's shared animation clock.
//
// OpenTUI 0.8 runs every animation on one clock: renderer.onAnimationTick fires
// each subscriber's tick inside one frame, so two panels that animate cost one
// frame rather than two. The rate is the same either way; what changes is how
// many frames are drawn to produce it.
export const SPIN_FPS = 1000 / SPIN_MS

// A repaint clock, and the function that stops it.
//
// The host's shared clock is the one to use, but this plugin is global -- it
// loads on every machine this repository is installed on -- and a host older
// than OpenTUI 0.8 has no onAnimationTick. So the clock falls back to a timer
// there, at the same rate, and the caller supplies it because the timer is the
// caller's to own.
//
// The renderer is an argument rather than something reached for, so this stays a
// plain function a test can drive with a fake.
export const subscribeClock = (
    renderer: unknown,
    fps: number,
    tick: () => void,
    fallback: () => () => void,
): (() => void) => {
    const host = renderer as { onAnimationTick?: (rate: number, callback: () => void) => () => void } | undefined
    if (host !== undefined && typeof host.onAnimationTick === "function") {
        return host.onAnimationTick(fps, tick)
    }
    return fallback()
}

// The panel body, in provider order. A provider with no result yet is left out
// entirely rather than drawn as a placeholder: the section appears once the
// first fetch lands, and the fetches usually land together. A provider that
// failed is drawn, because a silent absence reads as "not connected".
export function buildPanel(usages: ReadonlyMap<string, Usage>, now: number, barWidth: number): Line[] {
    const lines: Line[] = []
    for (const provider of PROVIDERS) {
        const usage = usages.get(provider.id)
        if (usage === undefined) continue
        lines.push({ segments: [{ text: `• ${provider.label}`, tone: "label" }] })
        if ("error" in usage) {
            lines.push({ segments: [{ text: `  ${usage.error}`, tone: "error" }] })
            continue
        }
        if (usage.kind === "credit") {
            lines.push({ segments: [{ text: `  ${money(usage.credit)}`, tone: "muted" }] })
            continue
        }
        for (const window of usage.windows) {
            const percent = `${String(window.remaining).padStart(3, " ")}%`
            const reset = resetText(window.resetsAt, now)
            lines.push({
                segments: [
                    { text: `  ${window.label.padEnd(LABEL_WIDTH, " ")} `, tone: "muted" },
                    { text: bar(window.remaining, barWidth), tone: toneFor(window) },
                    { text: ` ${percent}${reset === "" ? "" : `  ${reset}`}`, tone: "muted" },
                ],
            })
        }
    }
    return lines
}
