import { verifyPublicDeployment } from './public_deployment_live_verifier.mjs'

const report = await verifyPublicDeployment({ kind: 'preview' })
console.log(JSON.stringify(report, null, 2))
