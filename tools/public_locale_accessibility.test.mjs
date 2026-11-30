import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { test } from 'node:test'

const root = resolve(import.meta.dirname, '..')
const output = resolve(root, '.vercel/output/static')
const read = file => readFileSync(resolve(output, file), 'utf8')

test('Myanmar Shop page uses localized static desktop and tablet checkout renders', () => {
  const english = read('shop/index.html')
  const myanmar = read('my/shop/index.html')
  const myanmarBody = myanmar.match(/<main\b[\s\S]*?<\/main>/)?.[0] || ''
  assert.match(english, /<html lang="en">/)
  assert.match(myanmar, /<html lang="my">/)
  for (const image of ['shop-checkout-820-en.png', 'shop-checkout-1200-en.png']) {
    assert.ok(english.includes(`/images/${image}`))
  }
  assert.ok(english.includes('Static app-interface render using synthetic sample records. No sale or payment is processed here.'))
  assert.ok(myanmar.includes('/images/shop-checkout-820-my.png'))
  assert.ok(myanmar.includes('/images/shop-checkout-1200-my.png'))
  assert.ok(!myanmar.includes('/images/shop-checkout-390-'))
  assert.ok(myanmar.includes('data-shop-locale-proof="myanmar"'))
  assert.ok(myanmar.includes('<source media="(max-width: 760px)" srcset="data:image/gif;base64,R0lGODlhAQABAAD/ACwAAAAAAQABAAACADs=">'))
  assert.ok(!myanmar.includes('id="shop"'))
  assert.match(myanmar, /ဆိုင်ကောင်တာအတွက် အရောင်း၊ အော်ဒါနှင့် လက်ကျန်စာရင်း/)
  assert.match(myanmar, /ဖွံ့ဖြိုးတည်ဆောက်နေဆဲ နယ်ပယ်များ/)
  assert.match(myanmar, /ကောင်တာအရောင်းတစ်ခု မှတ်တမ်းတင်ရန်/)
  assert.match(myanmar, /အော်ဒါတစ်ခုကို နောက်ဆက်တွဲ ဆောင်ရွက်ရန်/)
  assert.match(myanmar, /ပြန်မှာယူရန် လက်ကျန်ကို စစ်ဆေးရန်/)
  assert.match(myanmar, /aria-label="Shop ဖွံ့ဖြိုးရေး အာရုံစိုက်ရာများ"/)
  assert.match(myanmar, /Shop အကြောင်း လေ့လာရန်/)
  assert.doesNotMatch(myanmarBody, /အက်ပ်မျက်နှာပြင်ပုံ မရရှိသေးပါ|စာသားဖြင့်သာ အကျဉ်းချုပ်/)
  assert.match(myanmar, /SuperMega သို့ ဆက်သွယ်ရန်/)
  assert.match(myanmar, /href="\/my\/contact\/"/)
  assert.match(myanmarBody, /<figure class="platform-image shop-checkout-visual"/)
  assert.match(myanmarBody, /<source media="\(max-width: 900px\)" srcset="\/images\/shop-checkout-820-my\.png"/)
  assert.match(myanmarBody, /src="\/images\/shop-checkout-1200-my\.png"/)
  assert.match(myanmarBody, /alt="Shop အက်ပ်၏ မြန်မာဘာသာငွေရှင်းမျက်နှာပြင်တွင်/)
  assert.match(myanmarBody, /မြန်မာဘာသာနမူနာမှတ်တမ်းများဖြင့် ဖန်တီးထားသော အက်ပ်မျက်နှာပြင်ပုံသေသရုပ်ပြဖြစ်သည်။/)
  assert.match(myanmarBody, /ဤနေရာတွင် အရောင်း သို့မဟုတ် ငွေပေးချေမှု မလုပ်ဆောင်ပါ။/)
  assert.doesNotMatch(myanmarBody, /shop-grocery-photos\/|နမူနာကုန်ပစ္စည်းဓာတ်ပုံများသာ/)
  assert.match(myanmar, /Shop အကြောင်း လေ့လာရန်/)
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
  assert.match(shop, /ဖွံ့ဖြိုးတည်ဆောက်နေဆဲ နယ်ပယ်များ/)
  assert.match(shop, /ကောင်တာအရောင်းတစ်ခု မှတ်တမ်းတင်ရန်/)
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

test('contact form container stretches to fill the mobile contact layout', () => {
  const contact = read('contact/index.html')
  assert.match(contact, /\.contact-page \.contact-layout\s*\{[^}]*align-items:\s*stretch/)
})

test('site manifest positioning matches the limited public Shop preview', () => {
  const manifest = JSON.parse(readFileSync(resolve(root, 'site-manifest.json'), 'utf8'))
  assert.equal(manifest.company.positioning, 'Business software for Myanmar operators.')
  assert.match(manifest.company.supporting, /illustrative records/)
  assert.doesNotMatch(JSON.stringify(manifest.company), /POS-independent Shop Profit Control|Shop Profit Control/)
  assert.equal(manifest.customerProducts.find(product => product.id === 'shop').primaryCta.url,
    'https://app.supermega.dev/shop/?tab=today')
})
