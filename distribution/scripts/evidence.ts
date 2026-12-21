export const publicArticle = {
  xiaohongshu: /^https:\/\/www\.xiaohongshu\.com\/explore\/[a-f0-9]{24}$/i,
  wechat: /^https:\/\/mp\.weixin\.qq\.com\/s\/[\w-]+$/,
  zhihu: /^https:\/\/zhuanlan\.zhihu\.com\/p\/\d+$/,
  csdn: /^https:\/\/blog\.csdn\.net\/[\w-]+\/article\/details\/\d+$/,
  juejin: /^https:\/\/juejin\.cn\/post\/\d+$/,
};
export type Platform = keyof typeof publicArticle;

// Inputs are observations from one attempt. A button click is never proof.
export function outcome(action: string, facts: string[], url?: string, platform?: Platform) {
  const has = (fact: string) => facts.includes(fact);
  const allowed: Record<string, string[]> = {
    check: ['preflight'], fill: ['readback'],
    draft: ['submitted', 'saved', 'readback', 'reopened', 'rendered'],
    publish: ['reviewing', 'manual', 'submitted', 'published', 'public-match'],
  };
  if (!Object.hasOwn(allowed, action) || facts.some(f => f !== 'failed' && !allowed[action].includes(f)))
    throw new Error('Evidence does not match action');
  if (url && (!platform || !has('public-match') || !publicArticle[platform].test(url)))
    throw new Error('Expected a canonical public article URL for the selected platform');
  if (has('failed')) {
    if (facts.length !== 1) throw new Error('Conflicting evidence');
    return 'failed';
  }
  if (has('reviewing') || has('manual')) {
    if (facts.length !== 1) throw new Error('Conflicting evidence');
    return has('reviewing') ? 'review_pending' : 'awaiting_user';
  }
  if (action === 'publish' && has('submitted') && !has('public-match')) return 'unknown';
  if (has('public-match') && url) return 'publish_verified';
  if (has('published')) return 'published';
  if (has('reopened') && has('readback') && has('rendered')) return 'draft_verified';
  if (has('saved') || (has('reopened') && has('readback'))) return 'draft_saved';
  if (action === 'fill' && has('readback')) return 'filled';
  if (has('preflight')) return 'preflight_passed';
  return 'unknown';
}
