import { beforeEach, afterEach, test, expect } from 'bun:test';
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import { dispatch } from './dispatch';
import { reserve, record, lookup, queue, watch, delays } from './publication';
import { probeSource } from './review';

let cwd:string, dir:string;
beforeEach(()=>{
  cwd=process.cwd();
  dir=fs.mkdtempSync(path.join(os.tmpdir(),'dist-tracking-'));
  process.chdir(dir);
  fs.writeFileSync('post.md','version 1');
});
afterEach(()=>{ process.chdir(cwd); fs.rmSync(dir,{recursive:true,force:true}); });
const start = () => reserve('csdn','Author','post.md','Example').attempt;
const url='https://blog.csdn.net/example/article/details/123';

test('publish is gated before a second host can submit; draft and prepare never reserve', async()=>{
  fs.writeFileSync('a.png',Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=','base64'));
  fs.writeFileSync('post.md','---\nplatform: xiaohongshu\ntitle: Title\nimages:\n  - a.png\n---\nhello');
  const args=['--input','post.md','--account-name','Writer','--accepted','--authorized'];
  const draft=await dispatch(['xhs','draft',...args,'draft']);
  fs.rmSync(path.dirname(draft.manifest),{recursive:true});
  expect(fs.existsSync('.distribution/publication.sqlite')).toBe(false);
  const publish=['xhs','publish',...args,'publish'];
  const first=await dispatch(publish);
  try {
    expect(first.attempt.evidence).toBe('reserved');
    expect(fs.readFileSync('.gitignore','utf8')).toContain('/.distribution/');
    const dup=await dispatch(publish);
    expect(dup.stage).toBe('verify_only');
    expect(dup.submit_allowed).toBe(false);
    expect(dup.manifest).toBeUndefined();
    expect(dup.attempt.id).toBe(first.attempt.id);
    const prefix=['xhs','track','record',dup.attempt.id];
    expect((await dispatch([...prefix,'reviewing'])).status).toBe('review_pending');
    expect((await dispatch(['xhs','track','list'])).attempts[0].next).toBe('recheck_only');
    expect((await dispatch([...prefix,'published'])).next).toBe('verify_public_page');
    expect((await dispatch(publish)).stage).toBe('verify_only');
  } finally {fs.rmSync(path.dirname(first.manifest),{recursive:true});}
});

test('five channels stay independent, including manual publication and resume after restart',async()=>{
  for(const p of ['csdn','zhihu','wechat','juejin','xiaohongshu']){
    const args=[p,'track','adopt','--account-name','Writer','--input','post.md','--title','Article'];
    const a=await dispatch(args);
    expect(a.submit_allowed).toBe(false);
    expect((await dispatch([...args])).attempt.id).toBe(a.attempt.id);
    const result=await dispatch([p,'track','record',a.attempt.id,'manual']);
    expect(result.next).toBe('handoff');
    expect((await dispatch([p,'track','show',a.attempt.id])).next_check).toBeNull();
  }
  expect(queue('wechat')).toHaveLength(1);
});

test('rejection is terminal, exact retry requires a new revision and a single matching prior',()=>{
  const original=start();
  expect(()=>reserve('csdn','Author','post.md','New',original.id)).toThrow();
  record(original,'rejected');
  expect(()=>reserve('csdn','Author','post.md','New',original.id)).toThrow();
  fs.writeFileSync('post.md','revision');
  expect(reserve('csdn','Author','post.md','New').created).toBe(false);
  const next=reserve('csdn','Author','post.md','New',original.id);
  expect(next.attempt.previous).toBe(original.id);
  fs.writeFileSync('copy.md','version 1');
  expect(reserve('csdn','Author','copy.md','Copy').attempt.id).toBe(next.attempt.id);
  expect(()=>reserve('csdn','Author','post.md','New',original.id)).toThrow();
  expect(queue('csdn')).toHaveLength(1);
  expect(lookup('csdn',original.id).status).toBe('failed');
  expect(reserve('csdn','Other','post.md','New').created).toBe(true);
});

test('unknown and stale receipts cannot clear a guard or roll back verified evidence',()=>{
  const a=start();
  const b=record(a,'submitted');
  expect(()=>record(a,'not-sent')).toThrow();
  expect(()=>record(b,'not-sent')).toThrow();
  expect(()=>record(b,'public-match',url+'?token=test')).toThrow();
  expect(()=>record(b,'public-match','https://juejin.cn/post/1')).toThrow();
  expect(()=>lookup('zhihu',b.id)).toThrow();
  const published=record(b,'published');
  expect(()=>record(published,'uncertain')).toThrow();
  const final=record(published,'public-match',url);
  expect(final.status).toBe('publish_verified');
  expect(()=>record(final,'rejected')).toThrow();
  expect(start().url).toBe(url);
});

test('watch respects backoff, bounded polling, restart and explicit handoff',async()=>{
  let now=0;
  const sleep=async(ms:number)=>{now+=ms;};
  const clock=()=>now;
  const a=record(start(),'reviewing',undefined,now);
  const end=await watch(lookup('csdn',a.id),async()=> 'uncertain',sleep,clock);
  expect(now).toBe(delays.reduce((x,y)=>x+y,0));
  expect(end.status).toBe('review_pending');
  expect(end.due).toBeNull();
  expect((await watch(end,async()=>{throw Error('extra probe')},sleep,clock)).checks).toBe(4);
  const fresh=reserve('csdn','Other','post.md','Example').attempt;
  const login=await watch(record(fresh,'submitted',undefined,now),async()=> 'login',sleep,clock);
  expect(login.status).toBe('awaiting_user');
  expect(login.checks).toBe(1);
  expect(login.due).toBeNull();
});

test('read-only probe checks account, unique row, exact status and management URL',async()=>{
  const a=start();
  const source=probeSource(a,'.identity','.row','.status');
  const run=new Function('return '+source)();
  let status='发布成功！正在审核中',account='Author',rows=1;
  let url='https://mp.csdn.net/mp_blog/manage/article',requests=0;
  const locator=(selector:string):any=>({
    first:()=>locator(selector),waitFor:async()=>{},isVisible:async()=>true,
    filter:({has}:any)=>{expect(has).toBe('Example');return locator(selector);},
    count:async()=>selector==='css=.row'?rows:1,locator,
    innerText:async()=>selector==='css=.identity'?account:status,
  });
  const page={url:()=>url,goto:async()=>{requests++},locator,getByText:(s:string)=>s};
  expect(await run(page)).toBe('reviewing');
  status='审核未通过';expect(await run(page)).toBe('rejected');
  status='已发布';expect(await run(page)).toBe('published');
  account='Other';expect(await run(page)).toBe('manual');
  account='Author';rows=2;expect(await run(page)).toBe('manual');
  url='https://editor.csdn.net/md';expect(await run(page)).toBe('manual');
  expect(requests).toBe(5);
});

test('Chinese punctuation survives lookup and uncertain results never authorize a retry',async()=>{
  const title='开了 Pro？试试「额度」！';
  const a=reserve('zhihu','作者','post.md',title).attempt;
  expect(probeSource(a,'.account','.row','.state')).toContain(title);
  const pending=record(a,'uncertain',undefined,0);
  expect(()=>record(pending,'not-sent')).toThrow();
  const due=await dispatch(['zhihu','track','wait',a.id]);
  expect(due.inspect_now).toBe(true);
  expect(due.submit_allowed).toBe(false);
  const end=await watch(pending,async()=> 'published');
  expect(end.checks).toBe(1);
  expect(end.due).toBeNull();
});

test('handoff cannot erase an earlier submit, confirmed pre-send stop can recover',()=>{
  const a=start();
  const stopped=record(a,'not-sent');
  const retry=reserve('csdn','Author','post.md','Example',stopped.id).attempt;
  const handoff=record(record(retry,'submitted'),'login');
  expect(()=>record(handoff,'not-sent')).toThrow();
  expect(reserve('csdn','Author','post.md','Example').created).toBe(false);
});
