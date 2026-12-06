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

test('EN and MY Shop navigation keeps local product links and one shared sign-in destination', () => {
  const pairs = [
    [read('index.html'), 'en', 'Sign in', '/shop/', '/contact/'],
    [read('shop/index.html'), 'en', 'Sign in', '/shop/', '/contact/'],
    [read('my/index.html'), 'my', 'အကောင့်သို့ ဝင်ရန်', '/my/shop/', '/my/contact/'],
    [read('my/shop/index.html'), 'my', 'အကောင့်သို့ ဝင်ရန်', '/my/shop/', '/my/contact/'],
  ]
  for (const [html, language, label, shop, contact] of pairs) {
    assert.ok(html.includes('<html lang="' + language + '">'))
    const header = html.match(/<header class="site-header">([\s\S]*?)<\/header>/)?.[0] || ''
    assert.ok(header.includes('href="' + shop + '"'))
    assert.ok(header.includes('href="' + contact + '"'))
    assert.equal((header.match(/href="https:\/\/app\.supermega\.dev\/login"/g) || []).length, 1)
    assert.ok(header.includes('href="https://app.supermega.dev/login">' + label + '</a>'))
    assert.doesNotMatch(header, /app\.supermega\.dev\/login\?product=/)
  }
})

test('localized header accessible name and email privacy disclosures match each locale', () => {
  const englishHome = read('index.html')
  const myanmarHome = read('my/index.html')
  const englishPrivacy = read('privacy/index.html')
  const myanmarPrivacy = read('my/privacy/index.html')
  assert.match(englishHome, /aria-label="SuperMega home"/)
  assert.match(myanmarHome, /aria-label="SuperMega ပင်မစာမျက်နှာ"/)
  assert.doesNotMatch(myanmarHome, /aria-label="SuperMega home"/)
  assert.match(englishPrivacy, /If you email SuperMega about Shop, the message goes through your email app and email providers/)
  assert.match(englishPrivacy, /does not state a provider-specific email retention period/)
  assert.match(myanmarPrivacy, /Shop အကြောင်း SuperMega သို့ အီးမေးလ်ပို့ပါက/)
  assert.match(myanmarPrivacy, /ဝန်ဆောင်မှုပေးသူအလိုက် အီးမေးလ်သိမ်းဆည်းသည့်ကာလကို ဤစာမျက်နှာတွင် မဖော်ပြထားပါ။/)
  assert.doesNotMatch(myanmarPrivacy, /\bContact\b/)
  assert.doesNotMatch(englishPrivacy + myanmarPrivacy, /\b30[- ]day(?:s)?\b|30 ရက်/i)
})

test('Contact pages provide Shop mailto fallback and locale-matched Privacy without live intake', () => {
  const english = read('contact/index.html')
  const myanmar = read('my/contact/index.html')
  for (const [html, language, closed, development, emailLabel, privacyHref, privacyLabel, fallback] of [
    [english, 'en', 'For a question about Shop, use the email link. It opens your email app; nothing is sent until you choose to send it.', 'Shop is in development; pilot access is not open yet.', 'Email SuperMega about Shop', 'href="/privacy/"', 'Privacy notice', 'If your email app does not open, copy this address:'],
    [myanmar, 'my', 'Shop အကြောင်း မေးမြန်းရန် အီးမေးလ်လင့်ခ်ကို အသုံးပြုပါ။ ဤလင့်ခ်က သင့်အီးမေးလ်အက်ပ်ကို ဖွင့်ပေးပြီး သင်ကိုယ်တိုင် မပို့မချင်း မည်သည့်အီးမေးလ်မျှ ပို့မည်မဟုတ်ပါ။', 'Shop ကို ဖွံ့ဖြိုးတည်ဆောက်နေဆဲဖြစ်ပြီး စမ်းသပ်အသုံးပြုခွင့်ကို မဖွင့်ရသေးပါ။', 'Shop အကြောင်း SuperMega သို့ အီးမေးလ်ပို့ရန်', 'href="/my/privacy/"', 'ကိုယ်ရေးအချက်အလက်ဆိုင်ရာ အသိပေးချက်', 'သင့်အီးမေးလ်အက်ပ် မပွင့်ပါက ဤလိပ်စာကို ကူးယူပါ:'],
  ]) {
    assert.ok(html.includes(`<html lang="${language}">`))
    assert.ok(html.includes(closed))
    assert.ok(html.includes(development))
    assert.ok(html.includes(`href="mailto:swanhtet@supermega.dev">${emailLabel}</a>`))
    assert.ok(html.includes(fallback) && html.includes('<code>swanhtet@supermega.dev</code>'))
    if (language === 'my') assert.doesNotMatch(html, /\bContact\b/)
    assert.ok(html.includes(privacyHref))
    assert.ok(html.includes(privacyLabel))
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
