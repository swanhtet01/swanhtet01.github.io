import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { test } from 'node:test'

const root = resolve(import.meta.dirname, '..')
const output = resolve(root, '.vercel/output/static')
const read = file => readFileSync(resolve(output, file), 'utf8')

test('Shop page uses a readable mobile sale and locale-matched tablet and desktop renders', () => {
  const english = read('shop/index.html')
  const myanmar = read('my/shop/index.html')
  const myanmarBody = myanmar.match(/<main\b[\s\S]*?<\/main>/)?.[0] || ''
  assert.match(english, /<html lang="en">/)
  assert.match(myanmar, /<html lang="my">/)
  for (const image of ['sample-banana.png', 'sample-mango.png', 'shop-checkout-820-en.png', 'shop-checkout-1200-en.png']) {
    assert.ok(english.includes(`/images/${image}`))
  }
  assert.doesNotMatch(english, /shop-sell-390-en\.png|href="#shop-focus"/)
  assert.match(english, /class="shop-mobile-sale" aria-label="Sample basket"/)
  assert.match(english, /Read the sample basket/)
  assert.match(english, /Product and unit price/)
  assert.match(english, /Basket quantity/)
  assert.match(english, /Displayed total/)
  assert.match(english, /The displayed basket total is the sum of those sample line values\. It is not a payment receipt\./)
  assert.match(english, /<a class="button primary" href="\/contact\/">Go to Shop contact page<\/a>/)
  assert.equal((english.match(/class="shop-sample-disclosure"/g) || []).length, 0)
  assert.equal((english.match(/class="home-status"/g) || []).length, 1)
  assert.ok(myanmar.includes('/images/sample-banana.png'))
  assert.ok(myanmar.includes('/images/sample-mango.png'))
  assert.ok(myanmar.includes('/images/shop-checkout-820-my.png'))
  assert.ok(myanmar.includes('/images/shop-checkout-1200-my.png'))
  assert.doesNotMatch(myanmar, /shop-sell-390-my\.png|href="#shop-focus"/)
  assert.ok(!myanmar.includes('/images/shop-checkout-390-en.png'))
  assert.ok(!myanmar.includes('/images/shop-sell-390-en.png'))
  assert.ok(myanmar.includes('data-shop-locale-proof="myanmar"'))
  assert.match(myanmarBody, /<source media="\(max-width: 900px\)" srcset="\/images\/shop-checkout-820-my\.png"/)
  assert.ok(!myanmar.includes('id="shop"'))
  assert.match(myanmar, /ကောင်တာအရောင်းအတွက် နမူနာခြင်းတောင်း/)
  assert.match(myanmar, /ကုန်ပစ္စည်းနှင့် တစ်ယူနစ်ဈေး/)
  assert.match(myanmar, /ခြင်းတောင်းရှိ အရေအတွက်/)
  assert.match(myanmar, /ပြထားသော စုစုပေါင်းငွေ/)
  assert.match(myanmar, /aria-label="Shop နမူနာခြင်းတောင်း ရှင်းလင်းချက်"/)
  assert.match(myanmar, /class="shop-mobile-sale" aria-label="နမူနာခြင်းတောင်း"/)
  assert.match(myanmarBody, /id="shop-focus"/)
  assert.match(myanmarBody, /ပြထားသော ခြင်းတောင်းစုစုပေါင်းငွေသည် နမူနာစာရင်းတန်ဖိုးများ၏ စုစုပေါင်းဖြစ်ပြီး ငွေပေးချေမှုလက်ခံဖြတ်ပိုင်း မဟုတ်ပါ။/)
  assert.equal((myanmarBody.match(/class="shop-sample-disclosure"/g) || []).length, 0)
  assert.equal((myanmarBody.match(/class="home-status"/g) || []).length, 1)
  assert.match(myanmarBody, /ငှက်ပျောသီး \(တစ်ဖီး\) × ၂/)
  assert.doesNotMatch(myanmarBody, /အက်ပ်မျက်နှာပြင်ပုံ မရရှိသေးပါ|စာသားဖြင့်သာ အကျဉ်းချုပ်/)
  assert.match(myanmar, /href="\/my\/contact\/"/)
  assert.match(myanmarBody, /<figure class="platform-image shop-checkout-visual" id="shop-preview" aria-label="Shop အရောင်းလုပ်ငန်းစဉ် နမူနာ">/)
  assert.match(myanmarBody, /<source media="\(max-width: 900px\)" srcset="\/images\/shop-checkout-820-my\.png"/)
  assert.match(myanmarBody, /src="\/images\/shop-checkout-1200-my\.png" alt="နမူနာကုန်ပစ္စည်းများနှင့် စုစုပေါင်းငွေပါသော Shop အရောင်းမျက်နှာပြင်"/)
  assert.match(myanmarBody, /<figcaption>Shop နမူနာမျက်နှာပြင် — နမူနာဒေတာသာ ဖြစ်သည်။ ဤစာမျက်နှာတွင် အမှန်တကယ် အရောင်း သို့မဟုတ် ငွေပေးချေမှု မရှိပါ။<\/figcaption>/)
  assert.match(myanmarBody, /စမ်းသပ်အသုံးပြုခွင့်ကို ယခု မဖွင့်သေးပါ။/)
  assert.match(myanmarBody, /<a class="button primary" href="\/my\/contact\/">Shop အကြောင်း ဆက်သွယ်ရန်စာမျက်နှာသို့ သွားရန်<\/a>/)
  assert.doesNotMatch(myanmarBody, /\b(?:USD|MMK)\b|\$\s*\d|Mango \(each\)|Bananas \(bunch\)/i)
  assert.equal((myanmarBody.match(/class="shop-mobile-sale"/g) || []).length, 1)
  assert.doesNotMatch(myanmarBody, /shop-grocery-photos\/|နမူနာကုန်ပစ္စည်းဓာတ်ပုံများသာ/)
  assert.doesNotMatch(myanmar, /<meta[^>]+(?:name="description"|property="og:description")[^>]+interface images/)
  assert.doesNotMatch(myanmar, /"description":"[^"]*interface images/)
  assert.doesNotMatch(read('my/index.html'), /id="shop"/)
})

test('Myanmar company home offers a localized Shop path and truthful illustrative screen', () => {
  const home = read('my/index.html')
  const shop = read('my/shop/index.html')
  const body = home.match(/<main\b[\s\S]*?<\/main>/)?.[0] || ''
  assert.match(home, /<html lang="my">/)
  assert.match(home, /မြန်မာနိုင်ငံရှိ လုပ်ငန်းလုပ်ကိုင်သူများအတွက် လုပ်ငန်းသုံးဆော့ဖ်ဝဲ။/)
  assert.match(home, /SuperMega သည် လုပ်ငန်းသုံးဆော့ဖ်ဝဲ ဖန်တီးသည့် ကုမ္ပဏီဖြစ်သည်။/)
  assert.match(home, /မြင်နိုင်သော ခြင်းတောင်းအချက်အလက်များ/)
  assert.match(home, /Shop နမူနာမျက်နှာပြင်တွင် နမူနာကုန်ပစ္စည်းများ၊ ခြင်းတောင်းရှိ အရေအတွက်များနှင့် ဖော်ပြထားသည့် စုစုပေါင်းငွေကို မြင်နိုင်သည်။/)
  assert.match(home, /အောက်ပါ Shop မျက်နှာပြင်ပုံတွင် နမူနာကုန်ပစ္စည်းများ၊ ခြင်းတောင်းရှိ အရေအတွက်များနှင့် ပြထားသော စုစုပေါင်းငွေကို မြင်နိုင်သည်။/)
  assert.doesNotMatch(home, /ကုန်ပစ္စည်းရွေးခြင်း|အရေအတွက်ပြင်ခြင်း|နမူနာလုပ်ငန်း/)
  assert.match(home, /စမ်းသပ်အသုံးပြုခွင့်ကို ယခု မဖွင့်သေးပါ။/)
  assert.match(home, /aria-label="Shop ဆိုင်ရာ အချက်အလက်"/)
  assert.match(body, /<a class="button primary" href="\/my\/shop\/">Shop နမူနာကို ကြည့်ရန်<\/a>/)
  assert.match(home, /<a class="nav-link" href="\/my\/contact\/">ဆက်သွယ်ရန်<\/a>/)
  assert.doesNotMatch(body, /SuperMega သို့ ဆက်သွယ်ရန်|href="\/my\/contact\/"/)
  assert.doesNotMatch(body, /id="products"|id="shop"|id="home-shop-preview"|home-preview-picture/)
  assert.match(body, /class="home-proof-figure"/)
  assert.match(body, /\/images\/shop-checkout-820-my\.png/)
  assert.match(body, /\/images\/shop-checkout-1200-my\.png/)
  assert.match(body, /နမူနာကုန်စုံဒေတာဖြင့် ပြထားသော Shop မျက်နှာပြင်ဖြစ်သည်။/)
  assert.match(shop, /SuperMega/)
  assert.match(shop, /နမူနာခြင်းတောင်း အချက်အလက်/)
  assert.match(shop, /Shop အကြောင်း ဆက်သွယ်ရန်စာမျက်နှာသို့ သွားရန်/)
  assert.match(shop, /ဆက်သွယ်ရန်စာမျက်နှာမှ သင့်အီးမေးလ်အက်ပ်တွင် သင်ကိုယ်တိုင် ပြင်ဆင်နိုင်သည့် အီးမေးလ်မူကြမ်းကို ဖွင့်နိုင်ပါသည်။/)
  assert.match(shop, /သင့်အီးမေးလ်အက်ပ်တွင် “ပို့ရန်” ကိုနှိပ်မှသာ စာပို့မည်။/)
})

test('EN and MY Shop navigation stays local and omits unverified sign-in', () => {
  const pairs = [
    [read('index.html'), 'en', '/shop/', '/contact/'],
    [read('shop/index.html'), 'en', '/shop/', '/contact/'],
    [read('my/index.html'), 'my', '/my/shop/', '/my/contact/'],
    [read('my/shop/index.html'), 'my', '/my/shop/', '/my/contact/'],
  ]
  for (const [html, language, shop, contact] of pairs) {
    assert.ok(html.includes('<html lang="' + language + '">'))
    const header = html.match(/<header class="site-header">([\s\S]*?)<\/header>/)?.[0] || ''
    assert.ok(header.includes('href="' + shop + '"'))
    assert.ok(header.includes('href="' + contact + '"'))
    assert.doesNotMatch(header, /app\.supermega\.dev\/login|Sign in|အကောင့်သို့ ဝင်ရန်/)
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
  for (const home of [englishHome, myanmarHome]) {
    const header = home.match(/<header class="site-header">([\s\S]*?)<\/header>/)?.[0] || ''
    assert.ok(header.indexOf('class="locale-switch"') < header.indexOf('class="nav"'), 'keyboard order follows the phone header')
  }
  assert.match(englishPrivacy, /message reaches the SuperMega company mailbox through your email app and email providers/)
  assert.match(englishPrivacy, /How the public site measures visits and what happens when you choose to email SuperMega about Shop\./)
  assert.match(englishPrivacy, /Copies may exist in that mailbox and, if the message is handled, in company replies or internal forwards/)
  assert.match(englishPrivacy, /does not promise redaction, deletion, or a retention period/)
  assert.match(englishPrivacy, /href="mailto:swanhtet@supermega\.dev">Open privacy email draft<\/a>/)
  assert.match(englishPrivacy, /Nothing is sent until you press Send in your email app\. No response time is promised\./)
  assert.match(myanmarPrivacy, /SuperMega ၏ ကုမ္ပဏီအီးမေးလ်စာတိုက်ပုံးသို့ ရောက်ရှိပါသည်။/)
  assert.match(myanmarPrivacy, /အများပြည်သူသုံး ဝဘ်ဆိုက်က လာရောက်ကြည့်ရှုမှုများကို တိုင်းတာပုံနှင့် Shop အကြောင်း SuperMega သို့ အီးမေးလ်ပို့ရန် သင်ရွေးချယ်သောအခါ ဖြစ်ပေါ်ပုံ။/)
  assert.match(myanmarPrivacy, /ကုမ္ပဏီဘက်မှ ပြန်ကြားစာများ သို့မဟုတ် ကုမ္ပဏီအတွင်း ပြန်လည်ပို့စာများတွင် မိတ္တူများ ကျန်ရှိနိုင်ပါသည်။/)
  assert.match(myanmarPrivacy, /အချက်အလက်ဖုံးကွယ်ခြင်း၊ ဖျက်ခြင်း သို့မဟုတ် သိမ်းဆည်းထားမည့်ကာလတစ်ခုနှင့်ပတ်သက်၍ ဤစာမျက်နှာက ကတိမပေးပါ။/)
  assert.match(myanmarPrivacy, /href="mailto:swanhtet@supermega\.dev">ကိုယ်ရေးအချက်အလက်ဆိုင်ရာ အီးမေးလ်မူကြမ်းဖွင့်ရန်<\/a>/)
  assert.match(myanmarPrivacy, /သင့်အီးမေးလ်အက်ပ်တွင် “ပို့ရန်” ကိုနှိပ်မှသာ စာပို့မည်။ ပြန်ကြားမည့်အချိန်ကို ကတိမပေးပါ။/)
  for (const privacy of [englishPrivacy, myanmarPrivacy]) {
    const questions = privacy.match(/<section class="privacy-questions">([\s\S]*?)<\/section>/)?.[0] || ''
    assert.match(questions, /^<section class="privacy-questions"><h3>[^<]+<\/h3><div class="privacy-question-details">/)
    assert.match(questions, /<a class="button primary" href="mailto:swanhtet@supermega\.dev">/)
    assert.match(questions, /<\/div><\/section>$/)
  }
  assert.doesNotMatch(myanmarPrivacy, /\bContact\b/)
  assert.doesNotMatch(englishPrivacy + myanmarPrivacy, /href="\/(?:my\/)?contact\/">(?:Contact about Shop|Shop အကြောင်း ဆက်သွယ်ရန်)<\/a>/)
  assert.doesNotMatch(englishPrivacy + myanmarPrivacy, /\b[0-9]+\s*(?:minutes?|hours?|days?|weeks?|months?|years?)\b|[0-9၀-၉]+\s*(?:မိနစ်|နာရီ|ရက်|ပတ်|လ|နှစ်)/i)
})

test('Contact pages offer the verified company email without an on-site intake form', () => {
  const english = read('contact/index.html')
  const myanmar = read('my/contact/index.html')
  for (const [html, language, heading, prompt, action, sendInstruction, development, privacyHref, privacyLabel] of [
    [english, 'en', 'Email SuperMega', 'In your email, write a short question about Shop. Do not include payment details or customer records.', 'Open email draft', 'Nothing is sent until you press Send in your email app.', 'Shop is in development; pilot access is not open yet.', 'href="/privacy/"', 'Privacy notice'],
    [myanmar, 'my', 'SuperMega သို့ အီးမေးလ်ပို့ရန်', 'အီးမေးလ်တွင် Shop အကြောင်း မေးလိုသည်ကို အတိုချုံးရေးပါ။ ငွေပေးချေမှုအချက်အလက်များ သို့မဟုတ် ဖောက်သည်မှတ်တမ်းများ မထည့်ပါနှင့်။', 'အီးမေးလ်မူကြမ်းဖွင့်ရန်', 'သင့်အီးမေးလ်အက်ပ်တွင် “ပို့ရန်” ကိုနှိပ်မှသာ စာပို့မည်။', 'Shop ကို ဖွံ့ဖြိုးနေဆဲဖြစ်သည်။ စမ်းသပ်အသုံးပြုခွင့်ကို ယခု မဖွင့်သေးပါ။', 'href="/my/privacy/"', 'ကိုယ်ရေးအချက်အလက်ဆိုင်ရာ အသိပေးချက်'],
  ]) {
    assert.ok(html.includes(`<html lang="${language}">`))
    assert.ok(html.includes(heading))
    assert.ok(html.includes(prompt))
    assert.ok(html.includes(action))
    assert.ok(html.includes(sendInstruction))
    assert.ok(html.includes(development))
    assert.match(html, /href="mailto:swanhtet@supermega\.dev"/)
    assert.doesNotMatch(html, /mailto:swanhtet@supermega\.dev\?/)
    assert.match(html, /swanhtet@supermega\.dev/)
    if (language === 'my') assert.doesNotMatch(html, /\bContact\b/)
    assert.ok(html.includes(privacyHref))
    assert.ok(html.includes(privacyLabel))
    assert.doesNotMatch(html, /<form\b|<button\b|<input\b|<textarea\b|data-contact-form|\/api\/contact-submissions|fetch\(/i)
  }
  assert.doesNotMatch(english + myanmar, /Tell us what you sell|သင်ရောင်းချသည့်အရာများနှင့် Shop ဖြင့် ဖြေရှင်းလိုသည့်အခက်အခဲ/)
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
