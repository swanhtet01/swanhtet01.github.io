import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { test } from 'node:test'

const root = resolve(import.meta.dirname, '..')
const output = resolve(root, '.vercel/output/static')
const read = file => readFileSync(resolve(output, file), 'utf8')

test('Shop page uses locale-matched static phone, tablet and desktop checkout renders', () => {
  const english = read('shop/index.html')
  const myanmar = read('my/shop/index.html')
  const myanmarBody = myanmar.match(/<main\b[\s\S]*?<\/main>/)?.[0] || ''
  assert.match(english, /<html lang="en">/)
  assert.match(myanmar, /<html lang="my">/)
  for (const image of ['shop-sell-390-en.png', 'shop-checkout-820-en.png', 'shop-checkout-1200-en.png']) {
    assert.ok(english.includes(`/images/${image}`))
  }
  assert.match(english, /<source media="\(max-width: 480px\)" srcset="\/images\/shop-sell-390-en\.png"/)
  assert.match(english, /<a class="button primary" href="#shop-focus">View the sample counter flow<\/a>/)
  assert.match(english, /A counter sale, step by step/)
  assert.match(english, /Illustrative screen and flow use synthetic records/)
  assert.equal((english.match(/class="shop-sample-disclosure"/g) || []).length, 1)
  assert.equal((english.match(/class="home-status"/g) || []).length, 1)
  assert.ok(myanmar.includes('/images/shop-sell-390-my.png'))
  assert.ok(myanmar.includes('/images/shop-checkout-820-my.png'))
  assert.ok(myanmar.includes('/images/shop-checkout-1200-my.png'))
  assert.match(myanmar, /<source media="\(max-width: 480px\)" srcset="\/images\/shop-sell-390-my\.png"/)
  assert.ok(!myanmar.includes('/images/shop-checkout-390-en.png'))
  assert.ok(!myanmar.includes('/images/shop-sell-390-en.png'))
  assert.ok(myanmar.includes('data-shop-locale-proof="myanmar"'))
  assert.match(myanmarBody, /<source media="\(max-width: 900px\)" srcset="\/images\/shop-checkout-820-my\.png"/)
  assert.ok(!myanmar.includes('id="shop"'))
  assert.match(myanmar, /ဆိုင်ကောင်တာအတွက် အရောင်း၊ အော်ဒါနှင့် လက်ကျန်စာရင်း/)
  assert.match(myanmar, /ကောင်တာအရောင်းကို အဆင့်လိုက် ကြည့်ရန်/)
  assert.match(myanmar, /ကုန်ပစ္စည်းတစ်ခု ရွေးချယ်ရန်/)
  assert.match(myanmar, /လိုအပ်သောပစ္စည်းများကို ခြင်းတောင်းထဲ ထည့်ရန်/)
  assert.match(myanmar, /ပစ္စည်းများနှင့် စုစုပေါင်းကို ပြန်လည်စစ်ဆေးရန်/)
  assert.match(myanmar, /aria-label="Shop ကောင်တာအရောင်း နမူနာလုပ်ငန်းစဉ်"/)
  assert.match(myanmar, /href="#shop-focus">နမူနာကောင်တာအရောင်းလုပ်ငန်းစဉ်ကို ကြည့်ရန်<\/a>/)
  assert.match(myanmar, /href="#shop-focus"/)
  assert.match(myanmarBody, /id="shop-focus"/)
  assert.match(myanmarBody, /သရုပ်ပြမျက်နှာပြင်နှင့် လုပ်ငန်းစဉ်တွင် ဖန်တီးထားသော နမူနာမှတ်တမ်းများကို အသုံးပြုထားပါသည်။/)
  assert.equal((myanmarBody.match(/class="shop-sample-disclosure"/g) || []).length, 1)
  assert.equal((myanmarBody.match(/class="home-status"/g) || []).length, 1)
  assert.doesNotMatch(myanmarBody, /ငှက်ပျောသီး \(တစ်ဖီး\)|နမူနာစုစုပေါင်း: ၈,၅၀၀/)
  assert.doesNotMatch(myanmarBody, /အက်ပ်မျက်နှာပြင်ပုံ မရရှိသေးပါ|စာသားဖြင့်သာ အကျဉ်းချုပ်/)
  assert.match(myanmar, /SuperMega သို့ ဆက်သွယ်ရန်/)
  assert.match(myanmar, /href="\/my\/contact\/"/)
  assert.match(myanmarBody, /<figure class="platform-image shop-checkout-visual" id="shop-preview" aria-label="Shop အက်ပ်မျက်နှာပြင် နမူနာ">/)
  assert.match(myanmarBody, /<source media="\(max-width: 900px\)" srcset="\/images\/shop-checkout-820-my\.png"/)
  assert.match(myanmarBody, /src="\/images\/shop-checkout-1200-my\.png" alt="နမူနာကုန်ပစ္စည်းများနှင့် အရေအတွက်များပါသော Shop အရောင်းမျက်နှာပြင်"/)
  assert.match(myanmarBody, /<figcaption>သရုပ်ပြနမူနာအချက်အလက်များသာ ဖြစ်သည်။ ဤစာမျက်နှာတွင် အမှန်တကယ်အရောင်း သို့မဟုတ် ငွေပေးချေမှု မလုပ်ဆောင်ပါ။<\/figcaption>/)
  assert.match(myanmarBody, /သရုပ်ပြမျက်နှာပြင်နှင့် လုပ်ငန်းစဉ်တွင် ဖန်တီးထားသော နမူနာမှတ်တမ်းများကို အသုံးပြုထားပါသည်။/)
  assert.match(myanmarBody, /စမ်းသပ်အသုံးပြုခွင့်ကို မဖွင့်ရသေးပါ။/)
  assert.doesNotMatch(myanmarBody, /shop-grocery-photos\/|နမူနာကုန်ပစ္စည်းဓာတ်ပုံများသာ/)
  assert.match(myanmar, /ကောင်တာအရောင်းလုပ်ငန်းစဉ်ကို ကြည့်ရန်/)
  assert.doesNotMatch(myanmar, /<meta[^>]+(?:name="description"|property="og:description")[^>]+interface images/)
  assert.doesNotMatch(myanmar, /"description":"[^"]*interface images/)
  assert.doesNotMatch(read('my/index.html'), /id="shop"/)
})

test('Myanmar company home offers the localized Shop screen path without duplicating its preview', () => {
  const home = read('my/index.html')
  const shop = read('my/shop/index.html')
  const body = home.match(/<main\b[\s\S]*?<\/main>/)?.[0] || ''
  assert.match(home, /<html lang="my">/)
  assert.match(home, /မြန်မာနိုင်ငံရှိ လုပ်ငန်းလုပ်ကိုင်သူများအတွက် လုပ်ငန်းသုံးဆော့ဖ်ဝဲ။/)
  assert.match(home, /Shop သည် SuperMega ၏ သုံးစွဲသူများအတွက် ပထမဆုံးထုတ်ကုန်ဖြစ်ပြီး မြန်မာနိုင်ငံရှိ ကောင်တာအရောင်း၊ အော်ဒါနောက်ဆက်တွဲနှင့် လက်ကျန်စာရင်းအတွက် ဖွံ့ဖြိုးတည်ဆောက်နေပါသည်။/)
  assert.match(home, /စမ်းသပ်အသုံးပြုခွင့်ကို မဖွင့်ရသေးပါ။/)
  assert.match(home, /aria-label="Shop ဆိုင်ရာ အချက်အလက်"/)
  assert.match(body, /<a class="button primary" href="\/my\/shop\/">Shop ကို လေ့လာရန်<\/a>/)
  assert.match(home, /<a class="nav-link" href="\/my\/contact\/">ဆက်သွယ်ရန်<\/a>/)
  assert.doesNotMatch(body, /SuperMega သို့ ဆက်သွယ်ရန်|href="\/my\/contact\/"/)
  assert.doesNotMatch(body, /id="products"|id="shop"|id="home-shop-preview"|class="platform-image|home-preview-picture|\/images\/shop-/)
  assert.match(shop, /SuperMega/)
  assert.match(shop, /ကောင်တာအရောင်းကို အဆင့်လိုက် ကြည့်ရန်/)
  assert.match(shop, /ကုန်ပစ္စည်းတစ်ခု ရွေးချယ်ရန်/)
})

test('localized header accessible name and Privacy field disclosures match each locale', () => {
  const englishHome = read('index.html')
  const myanmarHome = read('my/index.html')
  const englishPrivacy = read('privacy/index.html')
  const myanmarPrivacy = read('my/privacy/index.html')
  const englishCollection = englishPrivacy.match(/We receive your name([\s\S]*?)<\/p>/)?.[0] ?? ''
  const myanmarCollection = myanmarPrivacy.match(/သင့်အမည်([\s\S]*?)<\/p>/)?.[0] ?? ''
  assert.match(englishHome, /aria-label="SuperMega home"/)
  assert.match(myanmarHome, /aria-label="SuperMega ပင်မစာမျက်နှာ"/)
  assert.doesNotMatch(myanmarHome, /aria-label="SuperMega home"/)
  for (const field of ['your name', 'email address', 'message', 'company name if provided']) {
    assert.ok(englishCollection.includes(field), `English Privacy disclosure includes ${field}`)
  }
  for (const field of ['အီးမေးလ်လိပ်စာ', 'မက်ဆေ့ချ်', 'ထည့်သွင်းထားပါက ကုမ္ပဏီအမည်']) {
    assert.ok(myanmarCollection.includes(field), `Myanmar Privacy disclosure includes ${field}`)
  }
  assert.doesNotMatch(englishPrivacy, /work email/)
  assert.match(myanmarPrivacy, /အီးမေးလ်လိပ်စာ/)
  assert.doesNotMatch(myanmarPrivacy, /လုပ်ငန်းသုံးအီးမေးလ်/)
})

test('Contact pages stay visibly closed and link to locale-matched Privacy without submission controls', () => {
  const english = read('contact/index.html')
  const myanmar = read('my/contact/index.html')
  for (const [html, language, status, href, label] of [
    [english, 'en', 'Online Contact submissions are currently closed.', 'href="/privacy/"', 'Privacy notice'],
    [myanmar, 'my', 'လက်ရှိ အွန်လိုင်းမှ ဆက်သွယ်မေးမြန်းမှုများကို လက်မခံသေးပါ။', 'href="/my/privacy/"', 'ကိုယ်ရေးအချက်အလက်ဆိုင်ရာ အသိပေးချက်'],
  ]) {
    assert.ok(html.includes(`<html lang="${language}">`))
    assert.ok(html.includes(status))
    assert.ok(html.includes(href))
    assert.ok(html.includes(label))
    assert.doesNotMatch(html, /<form\b|<button\b[^>]*type=["']submit|<input\b|<textarea\b|data-contact-form|\/api\/contact-submissions|fetch\(/i)
  }
  assert.match(english, /\.contact-page \.contact-closed\s*\{/)
})

test('site manifest positioning matches the limited public Shop preview', () => {
  const manifest = JSON.parse(readFileSync(resolve(root, 'site-manifest.json'), 'utf8'))
  assert.equal(manifest.company.positioning, 'Business software for Myanmar operators.')
  assert.match(manifest.company.supporting, /illustrative records/)
  assert.doesNotMatch(JSON.stringify(manifest.company), /POS-independent Shop Profit Control|Shop Profit Control/)
  assert.equal(manifest.customerProducts.find(product => product.id === 'shop').primaryCta.url,
    'https://app.supermega.dev/shop/?tab=today')
})
