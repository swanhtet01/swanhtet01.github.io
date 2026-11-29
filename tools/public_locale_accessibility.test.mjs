import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { test } from 'node:test'

const root = resolve(import.meta.dirname, '..')
const output = resolve(root, '.vercel/output/static')
const read = file => readFileSync(resolve(output, file), 'utf8')

test('Myanmar Shop page does not present English-only checkout captures', () => {
  const english = read('shop/index.html')
  const myanmar = read('my/shop/index.html')
  assert.match(english, /<html lang="en">/)
  assert.match(myanmar, /<html lang="my">/)
  for (const viewport of ['390', '820', '1200']) {
    assert.ok(english.includes(`/images/shop-checkout-${viewport}-en.png`))
    assert.ok(!myanmar.includes(`/images/shop-checkout-${viewport}-en.png`))
  }
  assert.ok(!myanmar.includes('id="shop"'))
  assert.match(myanmar, /စာသားဖြင့်သာ ဖော်ပြထားပါသည်/)
  assert.match(myanmar, /အက်ပ်မျက်နှာပြင်ပုံ သို့မဟုတ် Shop ၏ တကယ့်လုပ်ဆောင်မှုကို မပြထားပါ/)
  assert.doesNotMatch(myanmar, /သရုပ်ပြမျက်နှာပြင်ပုံများ/)
  assert.doesNotMatch(myanmar, /interface-language-note/)
  assert.doesNotMatch(myanmar, /<meta[^>]+(?:name="description"|property="og:description")[^>]+interface images/)
  assert.doesNotMatch(myanmar, /"description":"[^"]*interface images/)
  assert.doesNotMatch(read('my/index.html'), /id="shop"/)
})

test('Myanmar company home is localized and offers a clear Shop details path without duplicating its preview', () => {
  const home = read('my/index.html')
  const shop = read('my/shop/index.html')
  const body = home.slice(home.indexOf('<body'))
  assert.match(home, /<html lang="my">/)
  assert.match(home, /မြန်မာနိုင်ငံရှိ လုပ်ငန်းလုပ်ကိုင်သူများအတွက် လုပ်ငန်းသုံးဆော့ဖ်ဝဲ။/)
  assert.match(home, /မြန်မာနိုင်ငံရှိ ဆိုင်များအတွက် ကောင်တာအရောင်း၊ အော်ဒါနောက်ဆက်တွဲနှင့် လက်ကျန်စာရင်းစီမံခန့်ခွဲမှုတို့အတွက် Shop ကို ဖွံ့ဖြိုးတည်ဆောက်နေပါသည်။/)
  assert.match(home, /စမ်းသပ်အသုံးပြုခွင့်ကို မဖွင့်ရသေးပါ။/)
  assert.match(home, /aria-label="Shop ဆိုင်ရာ အချက်အလက်"/)
  assert.match(body, /Shop အကြောင်း ကြည့်ရန်/)
  assert.match(body, /href="\/my\/shop\/"/)
  assert.match(body, /SuperMega သို့ ဆက်သွယ်ရန်/)
  assert.match(body, /href="\/my\/contact\/"/)
  assert.doesNotMatch(body, /id="products"|id="shop"|shop-checkout-|class="platform-image/)
  assert.match(shop, /SuperMega/)
  assert.match(shop, /စာသားဖြင့်သာ ဖော်ပြထားပါသည်/)
})

test('localized header accessible name and privacy email description match each locale', () => {
  const englishHome = read('index.html')
  const myanmarHome = read('my/index.html')
  const englishPrivacy = read('privacy/index.html')
  const myanmarPrivacy = read('my/privacy/index.html')
  assert.match(englishHome, /aria-label="SuperMega home"/)
  assert.match(myanmarHome, /aria-label="SuperMega ပင်မစာမျက်နှာ"/)
  assert.doesNotMatch(myanmarHome, /aria-label="SuperMega home"/)
  assert.match(englishPrivacy, /your name, email address, company/)
  assert.doesNotMatch(englishPrivacy, /work email/)
  assert.match(myanmarPrivacy, /အီးမေးလ်လိပ်စာ/)
  assert.doesNotMatch(myanmarPrivacy, /လုပ်ငန်းသုံးအီးမေးလ်/)
})

test('contact status messages use readable size and line spacing', () => {
  const contact = read('contact/index.html')
  const styles = [...contact.matchAll(/\.form-status\s*\{[^}]+\}/g)].map(match => match[0]).join('\n')
  assert.ok(styles.includes('.form-status'), 'form-status rule exists')
  assert.match(styles, /font-size:\s*14px/)
  assert.match(styles, /line-height:\s*1\.5/)
  assert.doesNotMatch(styles, /font-size:\s*12px/)
})

test('site manifest positioning matches the limited public Shop preview', () => {
  const manifest = JSON.parse(readFileSync(resolve(root, 'site-manifest.json'), 'utf8'))
  assert.equal(manifest.company.positioning, 'Business software for Myanmar operators.')
  assert.match(manifest.company.supporting, /illustrative records/)
  assert.doesNotMatch(JSON.stringify(manifest.company), /POS-independent Shop Profit Control|Shop Profit Control/)
  assert.equal(manifest.customerProducts.find(product => product.id === 'shop').primaryCta.url,
    'https://app.supermega.dev/shop/?tab=today')
})
