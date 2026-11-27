// What every iPhone can't see on its own: how widely a story is covered across all the outlets in
// feeds.json, not just the few a reader chose, and how many editors put it on their front page.
// Published as importance.json; each iPhone matches it against its own stories (by a link's
// fingerprint, else by the story's words) and ranks with it (`ImportanceSignals` in the app).
//
// No publisher's headline or text leaves this job: each story is its rare words (as in a breaking
// alert's subject), fingerprints of its links, and counts. Outlets whose terms reserve text and
// data mining (NO_MINING) are left out, as for breaking news.

import crypto from 'node:crypto'
import { words, NO_MINING } from './alerts.mjs'

/// A day of news, from 3 outlets up.
const WINDOW = 24 * 3600_000
const LIST_MIN_OUTLETS = 3
const MAX_STORIES = 200
/// Categories whose outlets are general news desks (the BBC, NPR, CBC…), as against specialist
/// press (CNBC, STAT, ESPN): a story general desks cover counts for more.
export const GENERAL_CATEGORIES = new Set(['World', 'Politics', 'US', 'Local'])

/** A link's fingerprint: the first 12 hex digits of its SHA-256. The app computes the same. */
export function fingerprint(url) {
  return crypto.createHash('sha256').update(url).digest('hex').slice(0, 12)
}

/**
 * How far up each link sits on the editors' front pages, 0–1 (`front` feeds, and feeds marked
 * `"front": true`). A feed in the editors' own order: 1 at the top, less further down. A
 * top-stories list sorted by time: being on it counts (0.6), not where.
 */
export function frontWeights(results) {
  const weights = new Map()
  for (const r of results) {
    if (!(r.feed.kind === 'front' || r.feed.front) || NO_MINING.has(r.feed.outlet)) continue
    const links = r.frontLinks ?? []
    const dates = links.map(l => l.date).filter(Number.isFinite)
    const sorted = dates.length > 2 && dates.slice(1).filter((d, i) => dates[i] >= d).length >= 0.9 * (dates.length - 1)
    links.slice(0, 30).forEach((l, rank) => {
      const w = sorted ? 0.6 : Math.max(0.2, 1 - rank / 15)
      const key = `${r.feed.outlet}|${l.url}`
      weights.set(key, Math.max(weights.get(key) ?? 0, w))
    })
  }
  return weights
}

/**
 * The day's stories, each grouped around one central article: an article joins when it shares
 * 3 rare words with the centre, or 2 in both headlines. Never through a third article, so a day
 * of news can't chain (Spain's election → the EU budget → an airline's bankruptcy). Rare = in at
 * least 2 and at most 1.5 % of the day's articles (15 at the least).
 */
export function coherentStories(articles, now = Date.now()) {
  const docs = articles
    .filter(a => !NO_MINING.has(a.outlet) && now - Date.parse(a.publishedAt) < WINDOW)
    .map(a => ({ a, all: new Set(words(`${a.title} ${a.snippet}`)), title: new Set(words(a.title)) }))
  const df = new Map()
  for (const d of docs) for (const w of d.all) df.set(w, (df.get(w) ?? 0) + 1)
  const most = Math.max(15, Math.round(docs.length * 0.015))
  const rare = w => { const n = df.get(w) ?? 0; return n >= 2 && n <= most }

  // Who shares enough with whom, through an index of the rare words.
  const byWord = new Map()
  docs.forEach((d, i) => { for (const w of d.all) if (rare(w)) byWord.set(w, [...(byWord.get(w) ?? []), i]) })
  const neighbours = docs.map(() => new Set())
  docs.forEach((d, i) => {
    const shared = new Map()
    for (const w of d.all) if (rare(w)) for (const j of byWord.get(w)) if (j !== i) shared.set(j, (shared.get(j) ?? 0) + 1)
    for (const [j, n] of shared) {
      if (n >= 3) { neighbours[i].add(j); continue }
      let inTitles = 0
      for (const w of d.title) if (rare(w) && docs[j].title.has(w)) inTitles++
      if (inTitles >= 2) neighbours[i].add(j)
    }
  })

  // The article whose neighbours span most outlets is the next story's centre.
  const taken = new Set()
  const reach = i => new Set([docs[i].a.outlet, ...[...neighbours[i]].filter(j => !taken.has(j)).map(j => docs[j].a.outlet)]).size
  const stories = []
  for (;;) {
    let centre = -1, best = 0
    docs.forEach((_, i) => { if (!taken.has(i)) { const r = reach(i); if (r > best) { best = r; centre = i } } })
    if (centre < 0 || best < LIST_MIN_OUTLETS) break
    const group = [centre, ...[...neighbours[centre]].filter(j => !taken.has(j))].map(i => { taken.add(i); return docs[i] })
    const counts = new Map()
    for (const d of group) for (const w of d.all) if (rare(w)) counts.set(w, (counts.get(w) ?? 0) + 1)
    const keywords = [...counts].filter(([, n]) => n * 2 >= group.length).sort((x, y) => df.get(x[0]) - df.get(y[0])).map(([w]) => w)
    if (keywords.length < 2) continue
    stories.push({
      keywords,
      urls: group.map(d => d.a.url),
      outletNames: [...new Set(group.map(d => d.a.outlet))],
      newest: Math.max(...group.map(d => Date.parse(d.a.publishedAt))),
    })
  }
  return stories
}

/** The day's stories by how widely and how prominently they're covered. */
export function importanceList(articles, results, generalOutlets, now = Date.now()) {
  const fronts = frontWeights(results)
  const byURL = new Map(articles.map(a => [a.url, a]))
  const stories = coherentStories(articles, now).map(s => {
    const general = s.outletNames.filter(o => generalOutlets.has(o)).length
    const special = s.outletNames.length - general
    // Each outlet's best place on its front page.
    const best = new Map()
    for (const url of s.urls) {
      const a = byURL.get(url)
      best.set(a.outlet, Math.max(best.get(a.outlet) ?? 0, fronts.get(`${a.outlet}|${url}`) ?? 0))
    }
    const front = [...best.values()].reduce((x, y) => x + y, 0)
    return {
      keywords: s.keywords.slice(0, 8),
      links: s.urls.map(fingerprint),
      outlets: s.outletNames.length,
      general,
      front: Math.round(front * 100) / 100,
      newest: new Date(s.newest).toISOString(),
      weight: Math.log(1 + general + 0.5 * special) + 0.5 * Math.log(1 + front),
    }
  })
  stories.sort((a, b) => b.weight - a.weight)
  return {
    generatedAt: new Date(now).toISOString(),
    stories: stories.slice(0, MAX_STORIES).map(({ weight, ...s }) => s),
  }
}
