import { Database } from 'bun:sqlite';
import fs from 'node:fs';
import path from 'node:path';
import { createHash, randomUUID } from 'node:crypto';
import { protectLedger } from './preferences';
import { publicArticle, type Platform } from './evidence';

type Status = 'unknown' | 'awaiting_user' | 'review_pending' | 'failed' | 'published' | 'publish_verified';
export type Attempt = {
  id: string; platform: Platform; account: string; title: string; source: string; digest: string;
  status: Status; evidence: string; url: string | null; previous: string | null;
  checks: number; due: number | null; updated: number; revision: number;
};
export const delays = [30, 90, 180, 300].map(seconds => seconds * 1000);
const hash = (s: string | Buffer) => createHash('sha256').update(s).digest('hex');
const normalize = (s: string) => s.trim().replace(/\s+/g,' ');
const observations = {
  submitted: 'unknown', uncertain: 'unknown', manual: 'awaiting_user', login: 'awaiting_user',
  reviewing: 'review_pending', rejected: 'failed', 'not-sent': 'failed',
  published: 'published', 'public-match': 'publish_verified',
} as const;

function transaction<T>(fn: (db: Database) => T): T {
  const file = '.distribution/publication.sqlite';
  protectLedger(file);
  const db = new Database(file, { create: true });
  try {
    db.exec('PRAGMA busy_timeout=5000');
    db.exec(`CREATE TABLE IF NOT EXISTS attempts (
      id TEXT PRIMARY KEY, platform TEXT, account TEXT, title TEXT, source TEXT, digest TEXT,
      status TEXT, evidence TEXT, url TEXT, previous TEXT UNIQUE, checks INTEGER, due INTEGER,
      updated INTEGER, revision INTEGER
    );`);
    return db.transaction(() => fn(db)).immediate();
  } finally { db.close(); }
}

function find(db: Database, platform: Platform, id: string) {
  const row = db.query('SELECT * FROM attempts WHERE platform=? AND id=?').get(platform,id) as Attempt | null;
  if (!row) throw new Error('Unknown attempt for this channel');
  return row;
}

export function summary(a: Attempt) {
  const next = a.status === 'publish_verified' ? 'done' : a.status === 'failed' ? 'diagnose'
    : a.status === 'published' ? 'verify_public_page' : a.status === 'awaiting_user' ? 'handoff'
    : a.due !== null ? 'recheck_only' : 'inspect_original';
  return { id:a.id, platform:a.platform, account:a.account, title:a.title, status:a.status,
    evidence:a.evidence, url:a.url, previous:a.previous, checks:a.checks, next,
    next_check:a.due === null ? null : new Date(a.due).toISOString(), updated:new Date(a.updated).toISOString() };
}

// Hold the write lock only for the local decision, never over a browser interaction.
export function reserve(platform: Platform, account: string, input: string, title: string,
  retry?: string, adopt = false, now = Date.now()) {
  account = normalize(account);
  title = normalize(title);
  if (!account || !title || /[\r\n\0]/.test(account+title)) throw new Error('Missing publication identity');
  if (/https?:\/\/[^\s]*[?#]|(?:cookie|token|password)=/i.test(account + ' ' + title))
    throw new Error('Do not put credentials or temporary URLs in publication identity');
  const real = fs.realpathSync(input);
  const source = hash(process.platform === 'win32' ? real.toLowerCase() : real);
  const digest = hash(fs.readFileSync(real));
  return transaction(db => {
    const matches = db.query(`SELECT a.* FROM attempts a WHERE platform=? AND account=?
      AND source IN (SELECT source FROM attempts WHERE platform=a.platform AND account=a.account
        AND (source=? OR title=? OR digest=?)) AND NOT EXISTS
        (SELECT 1 FROM attempts b WHERE b.previous=a.id)`).all(platform,account,source,title,digest) as Attempt[];
    if (matches.length > 1) throw new Error('Ambiguous publication history; inspect originals');
    const prior = matches[0];
    if (prior && !retry) return { created:false, attempt:prior };
    if (retry && (!prior || retry !== prior.id || prior.status !== 'failed' || prior.source !== source ||
      (prior.evidence === 'rejected' && digest === prior.digest)))
      throw new Error('Retry requires the failed original and a revised manuscript after rejection');
    const id = randomUUID();
    db.run('INSERT INTO attempts VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
      [id,platform,account,title,source,digest,'unknown',adopt ? 'adopted' : 'reserved',
       null,retry ?? null,0,null,now,0]);
    return { created:true, attempt:find(db,platform,id) };
  });
}

export function lookup(platform: Platform, id: string) {
  return transaction(db => find(db,platform,id));
}

export function queue(platform: Platform) {
  return transaction(db => (db.query(`SELECT * FROM attempts a WHERE platform=?
    AND NOT EXISTS (SELECT 1 FROM attempts b WHERE b.previous=a.id)
    ORDER BY updated DESC`).all(platform) as Attempt[]).map(summary));
}

export function record(a: Attempt, event: string, url?: string, now=Date.now(), probe=false) {
  if (!Object.hasOwn(observations,event)) throw new Error('Invalid publication observation');
  const status = observations[event as keyof typeof observations];
  if (event === 'public-match' ? (!url || !publicArticle[a.platform].test(url)) : url !== undefined)
    throw new Error('Only public-match accepts a canonical channel URL');
  if (a.status === 'publish_verified' || a.status === 'failed') throw new Error('Terminal attempt');
  if (a.status === 'published' && status !== 'publish_verified') throw new Error('Preserve published evidence');
  if (event === 'not-sent' && (!['reserved','adopted'].includes(a.evidence) || a.revision !== 0))
    throw new Error('Already submitted; inspect platform');
  if (event === 'submitted' && !['reserved','adopted','manual','login'].includes(a.evidence))
    throw new Error('Do not submit again; inspect original');
  const pending = status === 'review_pending' || status === 'unknown';
  // A temporary read failure is not a change in the platform's last confirmed state.
  const effective = event === 'uncertain' && a.status === 'review_pending' ? a.status : status;
  const checks = a.checks + Number(probe);
  const due = pending && checks < delays.length ? now + delays[checks] : null;
  return transaction(db => {
    const result = db.run(`UPDATE attempts SET status=?, evidence=?, url=?, checks=?, due=?, updated=?,
      revision=revision+1 WHERE id=? AND revision=?`,
      [effective,event,url ?? null,checks,due,now,a.id,a.revision]);
    if (!result.changes) throw new Error('Stale observation; read current attempt first');
    return find(db,a.platform,a.id);
  });
}

export async function watch(initial: Attempt, read: (a:Attempt)=>Promise<string>,
  sleep:(ms:number)=>Promise<unknown> = ms=>Bun.sleep(ms), clock=Date.now) {
  let a = initial;
  while (a.due !== null) {
    await sleep(Math.max(0,a.due-clock()));
    const current = lookup(a.platform,a.id);
    if (current.revision !== a.revision) return current;
    const event = await read(a);
    if (!['reviewing','published','rejected','uncertain','login','manual'].includes(event))
      throw new Error('Unexpected review response');
    a = record(a,event,undefined,clock(),true);
  }
  return a;
}
