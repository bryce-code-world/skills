import { expect, test } from 'bun:test';
import { headingPlan, checkSections, articleTitle, articleImages, verifyImages } from './wechat-draft';
test('only local image references and matching WeChat images in order', () => {
  for (const p of ['https://example.org/a.png', '../a.png','data:image/png,abc','/invalid.jpg'])
    expect(() => articleImages('![img](' + p + ')', process.cwd())).toThrow();
  const op = {thumb_media_id:'cover', image_urls:['http://mmbiz.qpic.cn/a/0','https://mmbiz.qpic.cn/b']};
  const actual = {thumb_media_id:'cover', content:'<img data-src="https://mmbiz.qpic.cn/a/640"><img src="https://mmbiz.qpic.cn/b">'};
  expect(verifyImages(op,actual,2)).toBe(2);
  expect(() => verifyImages(op,actual,1)).toThrow();
  expect(() => verifyImages(op,{...actual,thumb_media_id:'other'},2)).toThrow();
  op.image_urls.reverse();
  expect(() => verifyImages(op,actual,2)).toThrow();
});

test('reject oversized titles before upload', () => {
  expect(() => articleTitle('# ' + '题'.repeat(33) + '\n正文')).toThrow('32');
});

test('keep first section when title is only in front matter', () => {
  const src = '---\ntitle: "Article"\n---\n\nIntro\n\n## 1. First\n\n## 2. Next';
  const {sections, markdown} = headingPlan(src);
  expect(markdown).toContain('# DistributionTitle');
  expect(headingPlan('# Article\n## First').markdown).toBe('# Article\n## First');
  expect(() => checkSections(sections, '<h2>2. Next</h2>')).toThrow();
  checkSections(sections, '<h2><span>1. First</span></h2><h2>2. Next</h2>');
});
