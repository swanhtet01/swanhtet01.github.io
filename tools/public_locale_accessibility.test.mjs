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
  assert.doesNotMatch(myanmarBody, /Shop|Café|Service/)
  assert.equal((english.match(/src="\/images\/shop-checkout-820-en\.png"/g) || []).length, 4)
  assert.equal((myanmar.match(/src="\/images\/shop-checkout-820-my\.png"/g) || []).length, 4)
  assert.match(english, /<source media="\(min-width: 1101px\)" srcset="\/images\/shop-checkout-1200-en\.png" width="1200" height="900">/)
  assert.match(myanmar, /<source media="\(min-width: 1101px\)" srcset="\/images\/shop-checkout-1200-my\.png" width="1200" height="900">/)
  assert.doesNotMatch(english, /shop-checkout-390-en\.png|shop-checkout-1200-my\.png/)
  assert.doesNotMatch(myanmar, /shop-checkout-390-my\.png|shop-checkout-820-en\.png|shop-checkout-1200-en\.png/)
  assert.doesNotMatch(english, /shop-sell-390-en\.png|href="#shop-focus"|class="shop-mobile-sale"|\/images\/sample-banana\.png/)
  assert.match(english, /class="shop-mobile-proof"/)
  assert.match(english, /class="shop-proof-crop shop-proof-product"[\s\S]*class="shop-proof-crop shop-proof-basket"[\s\S]*class="shop-proof-crop shop-proof-total"/)
  assert.match(english, /alt="Product search and Add buttons in the Shop sample screen"/)
  assert.match(english, /The counter, in one view\./)
  assert.match(english, /Products, basket and total together\. Sample data only\./)
  assert.doesNotMatch(english, /<a class="button primary" href="\/contact\/">Contact us<\/a>|class="shop-hero-actions"/)
  assert.doesNotMatch(english, /Ask about Shop|See Shop screens/)
  assert.doesNotMatch(english, /class="shop-guide-list"|id="shop-focus"|class="shop-contact-bridge"/)
  assert.equal((english.match(/class="shop-sample-disclosure"/g) || []).length, 0)
  assert.equal((english.match(/class="home-status"/g) || []).length, 1)
  assert.doesNotMatch(myanmar, /shop-sell-390-my\.png|href="#shop-focus"/)
  assert.doesNotMatch(myanmar, /class="shop-mobile-sale"|\/images\/sample-banana\.png|\/images\/shop-sell-390-en\.png/)
  assert.ok(myanmar.includes('data-shop-locale-proof="myanmar"'))
  assert.match(myanmarBody, /<picture class="shop-checkout-picture"><source media="\(min-width: 1101px\)" srcset="\/images\/shop-checkout-1200-my\.png"[^>]*><img src="\/images\/shop-checkout-820-my\.png"/)
  assert.ok(!myanmar.includes('id="shop"'))
  assert.match(myanmar, /ကောင်တာအရောင်းကို တစ်မျက်နှာတည်းမှာ ကြည့်ပါ။/)
  assert.match(myanmar, /ပစ္စည်း၊ ခြင်းတောင်းနှင့် စုစုပေါင်းငွေကို တစ်နေရာတည်းတွင် ကြည့်ပါ။ နမူနာဒေတာသာ ပြထားသည်။/)
  assert.match(myanmar, /class="shop-mobile-proof"/)
  assert.match(myanmar, /class="shop-proof-crop shop-proof-product"[\s\S]*class="shop-proof-crop shop-proof-basket"[\s\S]*class="shop-proof-crop shop-proof-total"/)
  assert.doesNotMatch(myanmarBody, /id="shop-focus"|class="shop-guide-list"|class="shop-contact-bridge"/)
  assert.equal((myanmarBody.match(/class="shop-sample-disclosure"/g) || []).length, 0)
  assert.equal((myanmarBody.match(/class="home-status"/g) || []).length, 1)
  assert.doesNotMatch(myanmarBody, /အက်ပ်မျက်နှာပြင်ပုံ မရရှိသေးပါ|စာသားဖြင့်သာ အကျဉ်းချုပ်/)
  assert.match(myanmar, /href="\/my\/contact\/"/)
  assert.match(myanmarBody, /<figure class="platform-image shop-checkout-visual" id="shop-preview" aria-label="ဆိုင်အရောင်းလုပ်ငန်းစဉ် နမူနာ">/)
  assert.match(myanmarBody, /src="\/images\/shop-checkout-820-my\.png" alt="နမူနာကုန်ပစ္စည်းများနှင့် စုစုပေါင်းငွေပါသော ဆိုင်အရောင်းမျက်နှာပြင်"/)
  assert.match(myanmarBody, /alt="ဆိုင်နမူနာခြင်းတောင်းရှိ ပစ္စည်းများနှင့် အရေအတွက်များ"/)
  assert.match(myanmarBody, /alt="ဆိုင်နမူနာမျက်နှာပြင်ရှိ ပစ္စည်းရှာဖွေရန်အကွက်နှင့် ထည့်ရန်ခလုတ်များ"/)
  assert.match(myanmarBody, /alt="ဆိုင်နမူနာ စုစုပေါင်းငွေနှင့် ငွေသားအရောင်းခလုတ်"/)
  assert.match(myanmarBody, /<figcaption>ဆိုင်နမူနာမျက်နှာပြင် — နမူနာဒေတာသာ ဖြစ်သည်။ ဤစာမျက်နှာတွင် အမှန်တကယ် အရောင်း သို့မဟုတ် ငွေပေးချေမှု မရှိပါ။<\/figcaption>/)
  assert.match(myanmarBody, /စမ်းသပ်အသုံးပြုခွင့်ကို ယခု မဖွင့်သေးပါ။/)
  assert.doesNotMatch(myanmarBody, /<a class="button primary" href="\/my\/contact\/">ဆက်သွယ်ရန်<\/a>|class="shop-hero-actions"/)
  assert.doesNotMatch(myanmarBody, /\b(?:USD|MMK)\b|\$\s*\d|Mango \(each\)|Bananas \(bunch\)/i)
  assert.equal((myanmarBody.match(/class="shop-mobile-proof"/g) || []).length, 1)
  assert.doesNotMatch(myanmarBody, /shop-grocery-photos\/|နမူနာကုန်ပစ္စည်းဓာတ်ပုံများသာ/)
  assert.doesNotMatch(myanmar, /<meta[^>]+(?:name="description"|property="og:description")[^>]+interface images/)
  assert.doesNotMatch(myanmar, /"description":"[^"]*interface images/)
  assert.doesNotMatch(read('my/index.html'), /id="shop"/)
})

test('Myanmar company home offers a localized Shop entry and distinct workflow index', () => {
  const home = read('my/index.html')
  const shop = read('my/shop/index.html')
  const body = home.match(/<main\b[\s\S]*?<\/main>/)?.[0] || ''
  assert.doesNotMatch(body, /Shop|Café|Service/)
  assert.match(home, /<html lang="my">/)
  assert.match(home, /မြန်မာလုပ်ငန်းများအတွက် ဆော့ဖ်ဝဲ/)
  assert.match(body, /<h1>POS တစ်ခု၊ အရောင်းပုံစံ သုံးမျိုး။<\/h1>/)
  assert.match(body, /SuperMega သည် မြန်မာနိုင်ငံရှိ ဆိုင်များ၊ ကဖေးများနှင့် ဝန်ဆောင်မှုလုပ်ငန်းများအတွက် POS ထုတ်ကုန်တစ်ခုကို တည်ဆောက်နေပါသည်။/)
  assert.ok(body.indexOf('class="home-job"') < body.indexOf('class="home-workflow-index"'))
  assert.match(body, /<a class="button primary" href="\/my\/shop\/">ဆိုင်ကို ကြည့်ရန်<\/a>/)
  assert.match(body, /<strong>ဆိုင်<\/strong>[\s\S]*<strong>ကဖေး<\/strong>[\s\S]*<strong>ဝန်ဆောင်မှု<\/strong>/)
  assert.doesNotMatch(body, /<strong>(?:Shop|Café|Service)<\/strong>/)
  assert.match(body, /aria-label="ဖွံ့ဖြိုးတည်ဆောက်နေသော POS လုပ်ငန်းစဉ်များ"/)
  assert.match(body, /သရုပ်ပြနမူနာ/)
  assert.match(body, /ဖွံ့ဖြိုးတည်ဆောက်နေဆဲ/)
  assert.match(body, /နမူနာဒေတာသာ ဖြစ်သည်။ ဤဝဘ်ဆိုက်တွင် အရောင်း သို့မဟုတ် ငွေပေးချေမှု မလုပ်ဆောင်ပါ။/)
  assert.match(home, /<a class="nav-link" href="\/my\/contact\/">ဆက်သွယ်ရန်<\/a>/)
  assert.doesNotMatch(body, /class="home-contact-link"|href="\/my\/contact\/"|shop-hero-proof|shop-mobile-sale|shop-checkout-820|shop-checkout-1200|\bMMK\b/)
  assert.match(body, /class="home-product-entry journey-panel" id="home-shop-entry"/)
  assert.match(shop, /data-shop-locale-proof="myanmar"/)
  assert.match(shop, /shop-checkout-820-my\.png|shop-checkout-1200-my\.png/)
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

test('localized header accessible name and closed privacy status match each locale', () => {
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
  assert.match(englishPrivacy, /configured to use Vercel Web Analytics and Speed Insights on the production domains/)
  assert.match(englishPrivacy, /How the public site is configured for site measurement and the current privacy-contact status\./)
  assert.match(englishPrivacy, /If these tools run, Vercel may add the time of a visit/)
  assert.match(englishPrivacy, /Choosing the email link opens a draft in your email app; the message is sent only after you press Send\./)
  assert.match(englishPrivacy, /For a privacy question, email the SuperMega company mailbox directly\./)
  assert.match(myanmarPrivacy, /Vercel Web Analytics နှင့် Speed Insights အသုံးပြုနိုင်အောင် စီစဉ်ထားပါသည်။/)
  assert.match(myanmarPrivacy, /အီးမေးလ်လင့်ခ်ကို ရွေးချယ်ပါက သင့်အီးမေးလ်အက်ပ်တွင် မူကြမ်းတစ်စောင် ဖွင့်ပါမည်။/)
  assert.match(myanmarPrivacy, /ကိုယ်ရေးအချက်အလက်ဆိုင်ရာ မေးခွန်းရှိပါက SuperMega ၏ ကုမ္ပဏီအီးမေးလ်စာတိုက်ပုံးသို့ တိုက်ရိုက် အီးမေးလ်ပို့ပါ။/)
  for (const privacy of [englishPrivacy, myanmarPrivacy]) {
    const questions = privacy.match(/<section class="privacy-questions">([\s\S]*?)<\/section>/)?.[0] || ''
    assert.match(questions, /^<section class="privacy-questions"><h3>[^<]+<\/h3><div class="privacy-question-details">/)
    assert.match(questions, /<\/div><\/section>$/)
    assert.equal((privacy.match(/href="mailto:swanhtet@supermega\.dev"/g) || []).length, 1)
    assert.doesNotMatch(privacy, /<form\b|<button\b[^>]*type=["']submit|<input\b|<textarea\b|data-contact-form|\/api\/contact-submissions|fetch\(/i)
  }
  assert.doesNotMatch(myanmarPrivacy, /\bContact\b/)
  assert.doesNotMatch(englishPrivacy + myanmarPrivacy, /<a class="button primary" href="\/(?:my\/)?contact\/">/)
  assert.doesNotMatch(englishPrivacy + myanmarPrivacy, /\b(?:we|supermega)\s+(?:will|shall)\s+(?:reply|respond)|\b(?:reply|response)\s+(?:within|in)\b|(?:ပြန်ကြား|အကြောင်းပြန်).{0,24}(?:မည်|ပေးမည်)/i)
  assert.doesNotMatch(englishPrivacy + myanmarPrivacy, /How the public site measures visits|အများပြည်သူသုံး ဝဘ်ဆိုက်က လာရောက်ကြည့်ရှုမှုများကို တိုင်းတာပုံ|The public site uses Vercel Web Analytics|handle delivery to the SuperMega company mailbox|SuperMega ၏ ကုမ္ပဏီအီးမေးလ်စာတိုက်ပုံးသို့ ပို့ဆောင်ပါသည်။|seven English page paths|Core Web Vitals|Source code or a reachable script|No response time is promised|အင်္ဂလိပ်စာမျက်နှာလမ်းကြောင်း ခုနစ်ခု|ပြန်ကြားမည့်အချိန်ကို ကတိမပေးပါ။|telemetry/)
  assert.doesNotMatch(englishPrivacy + myanmarPrivacy, /\b[0-9]+\s*(?:minutes?|hours?|days?|weeks?|months?|years?)\b|[0-9၀-၉]+\s*(?:မိနစ်|နာရီ|ရက်|ပတ်|လ|နှစ်)/i)
})

test('EN and MY Home keep one primary Shop action without an intake action', () => {
  for (const [html, mainHref, primaryAction, heading, status] of [
    [read('index.html'), '/shop/', 'Explore Shop', 'One POS. Three ways to sell.', 'Pilot access is not open.'],
    [read('my/index.html'), '/my/shop/', 'ဆိုင်ကို ကြည့်ရန်', 'POS တစ်ခု၊ အရောင်းပုံစံ သုံးမျိုး။', 'စမ်းသပ်အသုံးပြုခွင့်ကို ယခု မဖွင့်သေးပါ။'],
  ]) {
    const main = html.match(/<main\b[\s\S]*?<\/main>/)?.[0] || ''
    assert.equal((main.match(/class="button primary"/g) || []).length, 1)
    assert.ok(main.includes(`<a class="button primary" href="${mainHref}">${primaryAction}</a>`))
    assert.ok(main.includes(`<h1>${heading}</h1>`) && main.includes(`<p class="home-status">${status}</p>`))
    assert.doesNotMatch(main, /href="\/(?:my\/)?contact\/"|mailto:|pilot applications|support requests/)
  }
  const englishMain = read('index.html').match(/<main\b[\s\S]*?<\/main>/)?.[0] || ''
  const myanmarMain = read('my/index.html').match(/<main\b[\s\S]*?<\/main>/)?.[0] || ''
  assert.match(englishMain, /<h2>SuperMega POS<\/h2>/)
  assert.match(englishMain, /Shop is an illustrative counter preview\. Café and Service templates are in development\./)
  assert.match(myanmarMain, /<h2>SuperMega POS<\/h2>/)
  assert.match(myanmarMain, /ကဖေးနှင့် ဝန်ဆောင်မှုလုပ်ငန်းပုံစံများကို ဖွံ့ဖြိုးနေဆဲဖြစ်သည်/)
  assert.doesNotMatch(myanmarMain, /Café and Service templates/)
})

test('Contact pages state that pilot and support intake are closed', () => {
  const english = read('contact/index.html')
  const myanmar = read('my/contact/index.html')
  for (const [html, language, heading, closedBody, privacyHref, privacyLabel] of [
    [english, 'en', 'Get in touch.', 'This website isn’t taking pilot applications or support requests.', 'href="/privacy/"', 'Privacy notice'],
    [myanmar, 'my', 'ဆက်သွယ်လိုက်ပါ။', 'ဤဝဘ်ဆိုက်မှ စမ်းသပ်အသုံးပြုခွင့် လျှောက်ထားမှုများ သို့မဟုတ် အကူအညီတောင်းဆိုမှုများကို လက်မခံသေးပါ။', 'href="/my/privacy/"', 'ကိုယ်ရေးအချက်အလက်ဆိုင်ရာ အသိပေးချက်'],
  ]) {
    assert.ok(html.includes(`<html lang="${language}">`))
    if (language === 'my') assert.doesNotMatch(html.match(/<main\b[\s\S]*?<\/main>/)?.[0] || '', /Shop|Café|Service/)
    assert.ok(html.includes(heading))
    assert.ok(html.includes(closedBody))
    assert.match(html, /class="contact-closed journey-panel"/)
    assert.equal((html.match(/href="mailto:swanhtet@supermega\.dev"/g) || []).length, 1)
    assert.ok(html.includes(language === 'my' ? 'အီးမေးလ်မူကြမ်းဖွင့်ရန်' : 'Open email draft'))
    assert.ok(html.includes(language === 'my' ? 'သင့်အီးမေးလ်အက်ပ်တွင် “ပို့ရန်” ကိုနှိပ်မှသာ စာပို့မည်။' : 'Nothing is sent until you press Send in your email app.'))
    if (language === 'my') assert.doesNotMatch(html, /\bContact\b/)
    assert.ok(html.includes(privacyHref))
    assert.ok(html.includes(privacyLabel))
    assert.doesNotMatch(html, /<form\b|<button\b|<input\b|<textarea\b|data-contact-form|\/api\/contact-submissions|fetch\(/i)
  }
  assert.match(english, /<meta name="description" content="Contact SuperMega with a question about Shop or the company\. Shop pilot access is not open yet\."/)
  assert.match(myanmar, /ဤဝဘ်ဆိုက်မှ စမ်းသပ်အသုံးပြုခွင့် လျှောက်ထားမှုများ သို့မဟုတ် အကူအညီတောင်းဆိုမှုများကို လက်မခံသေးပါ။/)
  assert.doesNotMatch(english + myanmar, /business workflow|workflow you want to improve|Tell us a little about your business|which company workflow should run better|သင့်လုပ်ငန်းစဉ်|သင့်လုပ်ငန်းနှင့် လိုအပ်ချက်/)
  assert.match(english, /\.contact-page \.contact-closed\s*\{/)
})

test('site manifest positioning matches the limited public Shop preview', () => {
  const manifest = JSON.parse(readFileSync(resolve(root, 'site-manifest.json'), 'utf8'))
  assert.equal(manifest.company.positioning, 'Business software for Myanmar.')
  assert.match(manifest.company.statement, /SuperMega POS and its Shop, Café, and Service templates are in development/)
  assert.match(manifest.company.statement, /pilot access is closed/)
  assert.match(manifest.pages.find((page) => page.route === '/shop/')?.description || '', /illustrative retail template for SuperMega POS/)
  assert.match(manifest.company.supporting, /illustrative records/)
  assert.doesNotMatch(JSON.stringify(manifest.company), /POS-independent Shop Profit Control|Shop Profit Control/)
  assert.equal(manifest.customerProducts.find(product => product.id === 'shop').primaryCta.url,
    'https://app.supermega.dev/shop/?tab=today')
})
