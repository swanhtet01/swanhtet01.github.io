import { parsePreviewAppBinding } from './public_preview_navigation.mjs'

export function previewProfile({ profile, expectedCommit, appBinding }) {
  if (!['production-contract', 'isolated-pair', 'public-only-preview'].includes(profile)) throw new Error('public_preview_profile_required')
  if (!/^[a-f0-9]{40}$/.test(expectedCommit || '')) throw new Error('public_preview_commit_required')
  if (profile === 'production-contract') {
    if (appBinding !== undefined) throw new Error('public_preview_binding_unexpected')
    return { profile, expectedCommit, app: null }
  }
  if (profile === 'public-only-preview') {
    if (appBinding !== undefined) throw new Error('public_preview_binding_unexpected')
    return { profile, expectedCommit, app: null }
  }
  const app = parsePreviewAppBinding(appBinding, expectedCommit, expectedCommit)
  if (!app) throw new Error('public_preview_binding_required')
  return { profile, expectedCommit, app }
}

export function validatePreviewContact(contact) {
  if (contact === null || contact?.status !== 'not_found' || Object.keys(contact).length !== 1) {
    throw new Error('public_preview_contact_posture_wrong')
  }
}

export function publicAnchorHrefs(html) {
  // Parse every anchor, including single-quoted or unquoted attributes, so a
  // second email action cannot disappear from the one-draft contract.
  return [...String(html).matchAll(/<a\b[^>]*>/gi)].map(match => {
    const attributes = [...match[0].matchAll(/\bhref\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))/gi)]
    if (attributes.length !== 1) throw new Error('public_preview_anchor_shape_invalid')
    const href = attributes[0][1] ?? attributes[0][2] ?? attributes[0][3]
    return href.replace(/&(?:amp|quot|apos|lt|gt|#\d+|#x[\da-f]+);/gi, entity => {
      const named = { '&amp;': '&', '&quot;': '"', '&apos;': "'", '&lt;': '<', '&gt;': '>' }
      if (named[entity.toLowerCase()]) return named[entity.toLowerCase()]
      return String.fromCodePoint(parseInt(entity.slice(entity[2].toLowerCase() === 'x' ? 3 : 2, -1), entity[2].toLowerCase() === 'x' ? 16 : 10))
    })
  })
}

export function validatePreviewLinks(html, policy, products, options = {}) {
  const expected = policy.profile === 'public-only-preview' ? ['shop'] : ['shop', 'website', 'ecommerce']
  const active = products.filter(product => expected.includes(product.id))
  if (active.length !== expected.length || new Set(active.map(product => product.id)).size !== expected.length) throw new Error('public_preview_active_products_invalid')
  const origin = policy.app?.origin || 'https://app.supermega.dev'
  const hrefs = publicAnchorHrefs(html)
  const publicOrigin = options.publicOrigin || 'https://supermega.dev'
  for (const href of hrefs) {
    if (!href || /[\s\\]|%|&(?:#|[a-z]+;)/i.test(href) || href.startsWith('//')) throw new Error('public_preview_href_unsafe')
    if (/\/plant(?:\/|\?|#|$)|\/operations\/production|[?&](?:product|demo)=(?:plant|production|factory)(?:&|$)/i.test(href)) throw new Error('public_preview_retired_entry')
    if (href.startsWith('mailto:')) {
      if (href !== 'mailto:swanhtet@supermega.dev'
        || !['/contact/', '/my/contact/', '/privacy/', '/my/privacy/'].includes(options.route)) {
        throw new Error('public_preview_mailto_unavailable')
      }
      continue
    }
    const url = new URL(href, publicOrigin)
    if (url.username || url.password || url.protocol !== 'https:') throw new Error('public_preview_href_unsafe')
    if (url.origin === origin) {
      throw new Error('public_preview_app_link_unavailable')
    } else if (url.origin !== publicOrigin) throw new Error('public_preview_production_escape')
    else {
      const routes = policy.profile === 'public-only-preview'
        ? ['/', '/shop/', '/contact/', '/privacy/', '/my/', '/my/shop/', '/my/contact/', '/my/privacy/']
        : ['/', '/shop/', '/website/', '/ecommerce/', '/contact/', '/privacy/', '/my/', '/my/shop/', '/my/contact/', '/my/privacy/']
      if (!routes.includes(url.pathname)) throw new Error('public_preview_public_route_invalid')
    }
  }
  return { activeProducts: active.map(product => product.id), pairedOrigin: origin }
}

function visibleText(html) {
  return String(html || '')
    .replace(/<script\b[^>]*>[\s\S]*?<\/script\s*>/gi, ' ')
    .replace(/<style\b[^>]*>[\s\S]*?<\/style\s*>/gi, ' ')
    .replace(/<[^>]*>/g, ' ')
    .replace(/&nbsp;/gi, ' ')
    .replace(/&amp;/gi, '&')
    .replace(/&lt;/gi, '<')
    .replace(/&gt;/gi, '>')
    .replace(/&quot;/gi, '"')
    .replace(/&#39;|&apos;/gi, "'")
    .replace(/&#(\d+);/g, (_, value) => String.fromCodePoint(Number(value)))
    .replace(/&#x([\da-f]+);/gi, (_, value) => String.fromCodePoint(parseInt(value, 16)))
    .replace(/\s+/g, ' ')
    .trim()
}

function mainParts(html, route) {
  const main = String(html || '').match(/<main\b[^>]*>([\s\S]*?)<\/main\s*>/i)
  if (!main) throw new Error(`public_preview_main_missing:${route}`)
  const heading = main[1].match(/<h1\b[^>]*>([\s\S]*?)<\/h1\s*>/i)
  if (!heading) throw new Error(`public_preview_heading_missing:${route}`)
  return {
    heading: visibleText(heading[1]),
    body: visibleText(main[1].replace(heading[0], ' ')),
  }
}

const MYANMAR_SCRIPT = /[\u1000-\u109f\ua9e0-\ua9ff\uaa60-\uaa7f]/g

export function validatePreviewLocaleContent(englishHtml, myanmarHtml, myanmarRoute) {
  if (typeof myanmarRoute !== 'string' || !myanmarRoute.startsWith('/my/')) {
    throw new Error('public_preview_myanmar_route_required')
  }
  const english = mainParts(englishHtml, myanmarRoute)
  const myanmar = mainParts(myanmarHtml, myanmarRoute)
  if (!MYANMAR_SCRIPT.test(myanmar.heading)) throw new Error(`public_preview_myanmar_heading_missing:${myanmarRoute}`)
  MYANMAR_SCRIPT.lastIndex = 0
  if (english.body.toLocaleLowerCase() === myanmar.body.toLocaleLowerCase()) {
    throw new Error(`public_preview_myanmar_body_matches_english:${myanmarRoute}`)
  }
  const meaningfulCharacters = [...myanmar.body.matchAll(MYANMAR_SCRIPT)].length
  MYANMAR_SCRIPT.lastIndex = 0
  if (meaningfulCharacters < 20) throw new Error(`public_preview_myanmar_content_missing:${myanmarRoute}`)
  return { route: myanmarRoute, myanmarCharacters: meaningfulCharacters }
}

export function validatePreviewDeployment(deployment, { origin, projectId, deploymentId, commit }) {
  if (!deployment || deployment.id !== deploymentId || deployment.projectId !== projectId
    || `https://${deployment.url}` !== origin || deployment.readyState !== 'READY'
    || !Object.hasOwn(deployment, 'target') || ![null, 'preview'].includes(deployment.target)
    || deployment.meta?.githubCommitSha !== commit) throw new Error('public_preview_provider_binding_mismatch')
}

export function validateProductionCandidateDeployment(deployment, { origin, projectId, deploymentId, commit }) {
  if (!deployment || deployment.id !== deploymentId || deployment.projectId !== projectId
    || `https://${deployment.url}` !== origin || deployment.readyState !== 'READY'
    || deployment.target !== 'production'
    || deployment.meta?.githubCommitSha !== commit) throw new Error('public_production_candidate_provider_binding_mismatch')
}
