import { readFile } from 'node:fs/promises'
import { resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const expectedProjectId = 'prj_Yaf0cZYbiFXcLkMcKaAm4alPWMhR'
const expectedTeamId = 'team_wI4l7ZgSxcEztQPSlCCYVeJ5'

export function validatePublicPreviewProjectLink(link, env = process.env) {
  if (env.VERCEL_PROJECT_ID !== expectedProjectId
    || env.PUBLIC_PREVIEW_PROJECT_ID !== expectedProjectId
    || env.VERCEL_ORG_ID !== expectedTeamId
    || link?.projectId !== expectedProjectId
    || link?.orgId !== expectedTeamId) throw new Error('public_preview_project_link_wrong')
  return { projectId: expectedProjectId, teamId: expectedTeamId }
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const link = JSON.parse(await readFile(resolve('.vercel', 'project.json'), 'utf8'))
  console.log(JSON.stringify({ ok: true, contract: 'supermega_public_preview_project_link.v1',
    ...validatePublicPreviewProjectLink(link) }))
}
