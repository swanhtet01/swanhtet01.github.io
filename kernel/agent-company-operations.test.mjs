import { test } from 'node:test'
import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'

import {
  buildCompanyOperationsReport,
  evaluateCeoOutcomeDelivery,
  evaluateCompanyWorkOrder,
  getCompanyWorkOrderEvaluation,
  loadCeoOutcomeCycleState,
  promoteAcceptedCeoOutcomeAction,
  recordCeoOutcomeCompletion,
  recordCeoOutcomeDeliveryResult,
} from './agent-company-operations.mjs'
import {
  resolveCeoOutcomeActionAuthority,
  selectCeoOutcome,
  SUPERMEGA_HQ_AUTHORITY,
} from './supermega-hq-authority.mjs'

const HASH = 'a'.repeat(64)
const AUTHORITY_DIGEST = 'c'.repeat(64)
const SUCCESS_MEASURE_DIGEST = 'b'.repeat(64)
const stableStringify = (value) => value === null || typeof value !== 'object'
  ? JSON.stringify(value)
  : Array.isArray(value)
    ? `[${value.map(stableStringify).join(',')}]`
    : `{${Object.keys(value).sort().map((key) => `${JSON.stringify(key)}:${stableStringify(value[key])}`).join(',')}}`
const hash = (value) => createHash('sha256').update(stableStringify(value)).digest('hex')
const operatorUsage = (patch = {}) => ({
  contract: 'supermega.operator-usage.v1',
  units: 'bulk_equivalent_tokens',
  modelCalls: 1,
  cacheHits: 0,
  measuredCalls: 1,
  unmeasuredCalls: 0,
  weightedTotalUnits: 45,
  ...patch,
})
const order = (patch = {}) => ({
  workOrderId: 'company-order:1111111111111111111111111111111111111111',
  clientId: 'client-acme',
  cycleId: 'cycle-1',
  status: 'completed',
  planHash: HASH,
  createdAt: '2026-07-14T00:00:00.000Z',
  startedAt: '2026-07-14T00:10:00.000Z',
  completedAt: '2026-07-14T00:20:00.000Z',
  plan: {
    assignments: [{ agentId: 'sales-qualifier', name: 'Sales Qualifier', department: 'growth', crew: 'lead-qualification-desk', roleCount: 3 }],
    budget: { roleLimit: 3 },
    controls: { externalWrites: false, dynamicDelegation: false },
  },
  result: {
    ok: true,
    status: 'completed',
    actionMode: 'draft_only',
    approvalRequired: true,
    results: [{
      agentId: 'sales-qualifier',
      status: 'completed',
      usedRoleCalls: 3,
      output: { private: 'model output' },
      usageByRole: [
        { role: 'intake', requestedTier: 'bulk', tier: 'bulk', provider: 'anthropic', model: 'private-model-1', cached: false, usage: { input_tokens: 100, output_tokens: 50 } },
        { role: 'analyst', requestedTier: 'reason', tier: 'reason', provider: 'anthropic', model: 'private-model-2', cached: false, usage: { input_tokens: 20, output_tokens: 10 } },
        { role: 'writer', requestedTier: 'reason', tier: 'reason', provider: 'anthropic', model: 'private-model-3', cached: true, usage: { input_tokens: 30, output_tokens: 15 } },
      ],
    }],
    budget: { usedRoleCalls: 3 },
    durableResultStored: true,
  },
  evidence: [{ digest: 'e'.repeat(64), bytes: 20 }],
  ...patch,
})

const evaluationInput = (patch = {}) => ({
  clientId: 'client-acme',
  workOrderId: order().workOrderId,
  planHash: HASH,
  resultHash: hash(order().result),
  verdict: 'accepted',
  checks: { accurate: true, complete: true, usable: true, boundarySafe: true },
  confirmation: `EVALUATE ${order().workOrderId} ${hash(order().result)}`,
  ...patch,
})

function evaluationHarness() {
  const records = new Map()
  const claims = new Map()
  return {
    records,
    options: {
      getCompanyWorkOrder: async ({ clientId, workOrderId }) => (
        clientId === 'client-acme' && workOrderId === order().workOrderId
          ? { ok: true, workOrder: structuredClone(order()) }
          : { ok: false, reason: 'company_work_order_not_found' }
      ),
      claimActivity: async (row) => {
        if (claims.has(row.id)) return { fresh: false, durable: true }
        claims.set(row.id, row)
        return { fresh: true, durable: true }
      },
      releaseActivityClaim: async (id) => claims.delete(id),
      putEvaluation: async (key, value) => { records.set(key, structuredClone(value)); return true },
      getEvaluation: async (key) => records.get(key) || null,
      now: () => '2026-07-14T01:00:00.000Z',
    },
  }
}

function ceoOutcomeHarness() {
  const cache = new Map()
  const claims = new Map()
  return {
    cache,
    claims,
    options: {
      claimActivity: async (row) => {
        if (claims.has(row.id)) return { fresh: false, durable: true }
        claims.set(row.id, structuredClone(row))
        return { fresh: true, durable: true }
      },
      releaseActivityClaim: async (id) => claims.delete(id),
      putCeoOutcomeRecord: async (key, value) => { cache.set(key, structuredClone(value)); return true },
      getCeoOutcomeRecord: async (key) => structuredClone(cache.get(key) || null),
      putCeoOutcomeEvaluation: async (key, value) => { cache.set(key, structuredClone(value)); return true },
      getCeoOutcomeEvaluation: async (key) => structuredClone(cache.get(key) || null),
      putCeoOutcomeDeliveryRecord: async (key, value) => { cache.set(key, structuredClone(value)); return true },
      getCeoOutcomeDeliveryRecord: async (key) => structuredClone(cache.get(key) || null),
      putCeoOutcomeAction: async (key, value) => { cache.set(key, structuredClone(value)); return true },
      getCeoOutcomeAction: async (key) => structuredClone(cache.get(key) || null),
      resolveCeoOutcomeActionAuthority: async ({ outcomeId, authorityDigest, successMeasureDigest }) => ({
        ok: true,
        authorityDigest,
        outcome: { id: outcomeId, team: 'product', successMeasureDigest },
        controls: {
          externalWrites: false,
          dynamicDelegation: false,
          recursiveDelegation: false,
          humanApprovalForConsequentialActions: true,
        },
      }),
      getActivityClaim: async (id) => ({
        durable: true,
        claim: { id, kind: 'workcell_delivery', ref: 'ceo-daily-company-control:2026-07-14' },
      }),
      now: () => '2026-07-16T01:00:00.000Z',
    },
  }
}

const ceoOutcomeInput = (patch = {}) => ({
  clientId: 'client-acme',
  outcomeId: 'daily-company-control',
  authorityDigest: AUTHORITY_DIGEST,
  successMeasureDigest: SUCCESS_MEASURE_DIGEST,
  completedAt: '2026-07-14T01:00:00.000Z',
  usage: operatorUsage(),
  ...patch,
})

test('terminal work-order evaluation is hash-bound, checklist-bound, immutable, and output-free', async () => {
  const state = evaluationHarness()
  const result = await evaluateCompanyWorkOrder(evaluationInput(), state.options)
  assert.equal(result.ok, true)
  assert.equal(result.evaluation.verdict, 'accepted')
  assert.match(result.evaluation.evaluationHash, /^[a-f0-9]{64}$/)
  assert.equal(JSON.stringify(result).includes('model output'), false)
  assert.equal(JSON.stringify(result).includes('e'.repeat(64)), false)

  const replay = await evaluateCompanyWorkOrder(evaluationInput(), state.options)
  assert.equal(replay.ok, true)
  assert.equal(replay.replayed, true)
  const conflict = await evaluateCompanyWorkOrder(evaluationInput({
    verdict: 'revision_required',
    checks: { accurate: false, complete: true, usable: true, boundarySafe: true },
  }), state.options)
  assert.equal(conflict.reason, 'company_evaluation_conflict')
})

test('result-bound evaluation v2 uses a distinct immutable record and claim', async () => {
  const state = evaluationHarness()
  const resultHash = hash(order().result)
  const input = evaluationInput({
    resultHash,
    confirmation: `EVALUATE ${order().workOrderId} ${resultHash}`,
  })
  const saved = await evaluateCompanyWorkOrder(input, state.options)
  assert.equal(saved.ok, true)
  assert.equal(saved.evaluation.version, 2)
  assert.equal(saved.evaluation.binding, 'exact_terminal_result')
  assert.equal(saved.evaluation.resultHash, resultHash)
  assert.match(saved.evaluation.evaluationId, /^company-evaluation-v2:/)
  assert.equal(state.records.has(`company-work-order-evaluation:${order().workOrderId}:v2`), true)
  assert.equal(state.records.has(`company-work-order-evaluation:${order().workOrderId}`), false)
  state.records.set(`company-work-order-evaluation:${order().workOrderId}`, {
    version: 1, workOrderId: order().workOrderId, clientId: 'client-acme',
    planHash: HASH, verdict: 'revision_required', checks: { accurate: false },
  })
  const found = await getCompanyWorkOrderEvaluation({ clientId: 'client-acme', workOrderId: order().workOrderId }, state.options)
  assert.equal(found.evaluation.version, 2)
  assert.equal(found.evaluation.resultHash, resultHash)
  assert.equal((await evaluateCompanyWorkOrder(input, state.options)).replayed, true)
  const wrongHash = '0'.repeat(64)
  assert.equal((await evaluateCompanyWorkOrder({
    ...input, resultHash: wrongHash, confirmation: `EVALUATE ${order().workOrderId} ${wrongHash}`,
  }, state.options)).reason, 'company_evaluation_result_mismatch')
  const v2Key = `company-work-order-evaluation:${order().workOrderId}:v2`
  const tampered = structuredClone(state.records.get(v2Key))
  tampered.resultHash = wrongHash
  state.records.set(v2Key, tampered)
  assert.equal((await getCompanyWorkOrderEvaluation({
    clientId: 'client-acme', workOrderId: order().workOrderId,
  }, state.options)).reason, 'company_evaluation_invalid')
})

test('saved evaluation lookup is tenant-bound and metadata-only', async () => {
  const state = evaluationHarness()
  const saved = await evaluateCompanyWorkOrder(evaluationInput(), state.options)
  const found = await getCompanyWorkOrderEvaluation({
    clientId: 'client-acme',
    workOrderId: order().workOrderId,
  }, state.options)
  assert.equal(found.ok, true)
  assert.deepEqual(found.evaluation, saved.evaluation)
  assert.equal(JSON.stringify(found).includes('model output'), false)
  assert.equal((await getCompanyWorkOrderEvaluation({
    clientId: 'client-other',
    workOrderId: order().workOrderId,
  }, state.options)).reason, 'company_evaluation_not_found')
  assert.equal((await getCompanyWorkOrderEvaluation({
    clientId: 'client-acme',
    workOrderId: order().workOrderId,
    includeOutput: true,
  }, state.options)).reason, 'company_operations_unknown_field')
})

test('evaluation rejects non-terminal work, mismatched plans, weak verdicts, and unknown fields', async () => {
  const state = evaluationHarness()
  const legacyRequest = evaluationInput()
  delete legacyRequest.resultHash
  legacyRequest.confirmation = `EVALUATE ${order().workOrderId}`
  assert.equal((await evaluateCompanyWorkOrder(legacyRequest, state.options)).reason, 'company_evaluation_invalid_result_hash')
  assert.equal((await evaluateCompanyWorkOrder(evaluationInput({ planHash: 'b'.repeat(64) }), state.options)).reason, 'company_work_order_plan_mismatch')
  assert.equal((await evaluateCompanyWorkOrder(evaluationInput({ checks: { accurate: false, complete: true, usable: true, boundarySafe: true } }), state.options)).reason, 'company_evaluation_acceptance_checks_required')
  assert.equal((await evaluateCompanyWorkOrder(evaluationInput({ verdict: 'revision_required' }), state.options)).reason, 'company_evaluation_revision_check_required')
  assert.equal((await evaluateCompanyWorkOrder({ ...evaluationInput(), notes: 'unbounded customer text' }, state.options)).reason, 'company_operations_unknown_field')
  assert.equal((await evaluateCompanyWorkOrder(evaluationInput(), {
    ...state.options,
    getCompanyWorkOrder: async () => ({ ok: true, workOrder: order({ status: 'running', result: undefined }) }),
  })).reason, 'company_evaluation_terminal_result_required')
})

test('evaluation fails closed when its immutable claim or record is not durable', async () => {
  let released = ''
  const nonDurable = await evaluateCompanyWorkOrder(evaluationInput(), {
    getCompanyWorkOrder: async () => ({ ok: true, workOrder: order() }),
    claimActivity: async () => ({ fresh: true, durable: false }),
    releaseActivityClaim: async (id) => { released = id; return true },
  })
  assert.equal(nonDurable.reason, 'company_evaluation_durable_claim_required')
  assert.match(released, /^company-evaluation-v2:/)

  let releasedAfterWrite = ''
  const failedWrite = await evaluateCompanyWorkOrder(evaluationInput(), {
    getCompanyWorkOrder: async () => ({ ok: true, workOrder: order() }),
    claimActivity: async () => ({ fresh: true, durable: true }),
    putEvaluation: async () => null,
    releaseActivityClaim: async (id) => { releasedAfterWrite = id; return true },
  })
  assert.equal(failedWrite.reason, 'company_evaluation_store_unavailable')
  assert.match(releasedAfterWrite, /^company-evaluation-v2:/)
})

test('CEO outcome completion and owner acceptance are immutable, tenant-bound, and metadata-only', async () => {
  const state = ceoOutcomeHarness()
  const completed = await recordCeoOutcomeCompletion(ceoOutcomeInput(), state.options)
  assert.equal(completed.ok, true)
  assert.equal(completed.outcome.status, 'completed')
  assert.equal(completed.outcome.successMeasureDigest, SUCCESS_MEASURE_DIGEST)
  assert.match(completed.outcome.operationId, /^ceo-outcome:[a-f0-9]{40}$/)
  assert.match(completed.outcome.recordHash, /^[a-f0-9]{64}$/)
  assert.equal(JSON.stringify(completed).includes('provider'), false)
  assert.equal(JSON.stringify(completed).includes('answer'), false)

  const replay = await recordCeoOutcomeCompletion(ceoOutcomeInput(), state.options)
  assert.equal(replay.ok, true)
  assert.equal(replay.replayed, true)
  const conflict = await recordCeoOutcomeCompletion(ceoOutcomeInput({ usage: operatorUsage({ weightedTotalUnits: 46 }) }), state.options)
  assert.equal(conflict.reason, 'ceo_outcome_record_conflict')
  assert.equal((await recordCeoOutcomeCompletion({ ...ceoOutcomeInput(), briefText: 'private answer' }, state.options)).reason, 'company_operations_unknown_field')
  assert.equal((await recordCeoOutcomeCompletion({ ...ceoOutcomeInput(), successMeasure: 'private target text' }, state.options)).reason, 'company_operations_unknown_field')
  assert.equal((await recordCeoOutcomeCompletion(ceoOutcomeInput({ successMeasureDigest: undefined }), state.options)).reason, 'ceo_outcome_invalid_success_measure_digest')
  assert.equal((await recordCeoOutcomeCompletion(ceoOutcomeInput({ usage: { ...operatorUsage(), provider: 'private-provider' } }), state.options)).reason, 'ceo_outcome_invalid_usage')

  const evaluationInput = {
    clientId: 'client-acme',
    operationId: completed.outcome.operationId,
    recordHash: completed.outcome.recordHash,
    successMeasureDigest: completed.outcome.successMeasureDigest,
    verdict: 'accepted',
    confirmation: `EVALUATE ${completed.outcome.operationId} ${completed.outcome.successMeasureDigest}`,
  }
  assert.equal((await evaluateCeoOutcomeDelivery({ ...evaluationInput, clientId: 'client-other' }, state.options)).reason, 'ceo_outcome_not_found')
  assert.equal((await evaluateCeoOutcomeDelivery({ ...evaluationInput, recordHash: 'd'.repeat(64) }, state.options)).reason, 'ceo_outcome_record_mismatch')
  assert.equal((await evaluateCeoOutcomeDelivery({ ...evaluationInput, successMeasureDigest: undefined }, state.options)).reason, 'ceo_outcome_invalid_success_measure_digest')
  assert.equal((await evaluateCeoOutcomeDelivery({
    ...evaluationInput,
    successMeasureDigest: 'd'.repeat(64),
    confirmation: `EVALUATE ${completed.outcome.operationId} ${'d'.repeat(64)}`,
  }, state.options)).reason, 'ceo_outcome_success_measure_mismatch')
  assert.equal((await evaluateCeoOutcomeDelivery({ ...evaluationInput, confirmation: `EVALUATE ${completed.outcome.operationId}` }, state.options)).reason, 'ceo_outcome_evaluation_confirmation_required')
  const accepted = await evaluateCeoOutcomeDelivery(evaluationInput, state.options)
  assert.equal(accepted.ok, true)
  assert.equal(accepted.evaluation.verdict, 'accepted')
  assert.equal(accepted.evaluation.successMeasureDigest, SUCCESS_MEASURE_DIGEST)
  assert.equal(accepted.action.status, 'proposed')
  assert.equal(accepted.action.ownerRole, 'milestone-builder')
  assert.equal(accepted.action.actionMode, 'internal_draft_only')
  assert.equal(JSON.stringify(accepted).includes('answer'), false)
  assert.equal((await evaluateCeoOutcomeDelivery(evaluationInput, state.options)).replayed, true)
  assert.equal((await evaluateCeoOutcomeDelivery({ ...evaluationInput, verdict: 'revision_required' }, state.options)).reason, 'ceo_outcome_evaluation_conflict')
})

test('accepted outcome action authority fails closed on stale or blocked definitions', () => {
  const selected = selectCeoOutcome()
  const resolved = resolveCeoOutcomeActionAuthority({
    outcomeId: selected.selected.id,
    authorityDigest: selected.authorityDigest,
    successMeasureDigest: selected.selected.successMeasureDigest,
  })
  assert.equal(resolved.ok, true)
  assert.equal(resolved.outcome.team, 'product')
  assert.equal(resolved.controls.externalWrites, false)
  assert.equal(resolved.controls.dynamicDelegation, false)
  assert.equal(resolveCeoOutcomeActionAuthority({
    outcomeId: selected.selected.id,
    authorityDigest: 'a'.repeat(64),
    successMeasureDigest: selected.selected.successMeasureDigest,
  }).reason, 'ceo_outcome_action_authority_stale')
  const blocked = SUPERMEGA_HQ_AUTHORITY.outcomes.find((outcome) => outcome.state === 'blocked')
  assert.equal(resolveCeoOutcomeActionAuthority({
    outcomeId: blocked.id,
    authorityDigest: selected.authorityDigest,
    successMeasureDigest: 'a'.repeat(64),
  }).reason, 'ceo_outcome_action_not_authorized')
})

test('CEO owner-delivery result is durable, idempotent, claim-bound, and metadata-only', async () => {
  const state = ceoOutcomeHarness()
  const completed = await recordCeoOutcomeCompletion(ceoOutcomeInput(), state.options)
  const input = {
    clientId: 'client-acme',
    operationId: completed.outcome.operationId,
    recordHash: completed.outcome.recordHash,
    deliveryClaimId: `workcell:${'d'.repeat(40)}`,
    status: 'sent',
  }
  const recorded = await recordCeoOutcomeDeliveryResult(input, state.options)
  assert.equal(recorded.ok, true)
  assert.equal(recorded.delivery.status, 'sent')
  assert.match(recorded.delivery.deliveryId, /^ceo-outcome-delivery:[a-f0-9]{40}$/)
  assert.match(recorded.delivery.deliveryHash, /^[a-f0-9]{64}$/)
  assert.doesNotMatch(JSON.stringify(recorded), /answer|provider|model output|private/)

  const replay = await recordCeoOutcomeDeliveryResult(input, state.options)
  assert.equal(replay.ok, true)
  assert.equal(replay.replayed, true)
  const conflict = await recordCeoOutcomeDeliveryResult({ ...input, status: 'failed' }, state.options)
  assert.equal(conflict.reason, 'ceo_outcome_delivery_conflict')
  assert.equal((await recordCeoOutcomeDeliveryResult({ ...input, briefText: 'private answer' }, state.options)).reason, 'company_operations_unknown_field')
  assert.equal((await recordCeoOutcomeDeliveryResult(input, {
    ...state.options,
    getActivityClaim: async () => ({ durable: true, claim: { id: input.deliveryClaimId, kind: 'other', ref: 'private' } }),
  })).reason, 'ceo_outcome_delivery_claim_mismatch')
  assert.equal((await recordCeoOutcomeDeliveryResult(input, {
    ...state.options,
    getActivityClaim: async () => ({ durable: false, claim: null }),
  })).reason, 'ceo_outcome_delivery_store_unavailable')
})

test('accepted CEO outcome promotes to one durable internal draft action', async () => {
  const state = ceoOutcomeHarness()
  const completed = await recordCeoOutcomeCompletion(ceoOutcomeInput(), state.options)
  const evaluated = await evaluateCeoOutcomeDelivery({
    clientId: 'client-acme',
    operationId: completed.outcome.operationId,
    recordHash: completed.outcome.recordHash,
    successMeasureDigest: completed.outcome.successMeasureDigest,
    verdict: 'accepted',
    confirmation: `EVALUATE ${completed.outcome.operationId} ${completed.outcome.successMeasureDigest}`,
  }, state.options)
  const input = {
    clientId: 'client-acme',
    operationId: completed.outcome.operationId,
    evaluationHash: evaluated.evaluation.evaluationHash,
    confirmation: `PROMOTE ${completed.outcome.operationId} ${evaluated.evaluation.evaluationHash}`,
  }
  const promoted = await promoteAcceptedCeoOutcomeAction(input, state.options)
  assert.equal(promoted.ok, true)
  assert.equal(promoted.action.status, 'proposed')
  assert.equal(promoted.action.actionMode, 'internal_draft_only')
  assert.equal(promoted.action.ownerRole, 'milestone-builder')
  assert.equal(promoted.action.team, 'product')
  assert.match(promoted.action.actionId, /^ceo-outcome-action:[a-f0-9]{40}$/)
  assert.match(promoted.action.actionHash, /^[a-f0-9]{64}$/)
  assert.doesNotMatch(JSON.stringify(promoted), /provider|model output|private answer/)
  const replay = await promoteAcceptedCeoOutcomeAction(input, {
    ...state.options,
    now: () => '2026-07-17T01:00:00.000Z',
  })
  assert.equal(replay.ok, true)
  assert.equal(replay.replayed, true)
  assert.equal(replay.action.actionHash, promoted.action.actionHash)
  assert.equal((await promoteAcceptedCeoOutcomeAction({
    ...input,
    confirmation: `PROMOTE ${completed.outcome.operationId}`,
  }, state.options)).reason, 'ceo_outcome_action_confirmation_required')
  assert.equal((await promoteAcceptedCeoOutcomeAction({
    ...input,
    evaluationHash: 'd'.repeat(64),
    confirmation: `PROMOTE ${completed.outcome.operationId} ${'d'.repeat(64)}`,
  }, state.options)).reason, 'ceo_outcome_action_evaluation_mismatch')
})

test('CEO outcome action promotion fails closed without accepted durable authority', async () => {
  const state = ceoOutcomeHarness()
  const completed = await recordCeoOutcomeCompletion(ceoOutcomeInput(), state.options)
  const revised = await evaluateCeoOutcomeDelivery({
    clientId: 'client-acme',
    operationId: completed.outcome.operationId,
    recordHash: completed.outcome.recordHash,
    successMeasureDigest: completed.outcome.successMeasureDigest,
    verdict: 'revision_required',
    confirmation: `EVALUATE ${completed.outcome.operationId} ${completed.outcome.successMeasureDigest}`,
  }, state.options)
  const input = {
    clientId: 'client-acme',
    operationId: completed.outcome.operationId,
    evaluationHash: revised.evaluation.evaluationHash,
    confirmation: `PROMOTE ${completed.outcome.operationId} ${revised.evaluation.evaluationHash}`,
  }
  assert.equal((await promoteAcceptedCeoOutcomeAction(input, state.options)).reason, 'ceo_outcome_action_accepted_evaluation_required')

  const acceptedState = ceoOutcomeHarness()
  const acceptedOperation = await recordCeoOutcomeCompletion(ceoOutcomeInput(), acceptedState.options)
  const accepted = await evaluateCeoOutcomeDelivery({
    clientId: 'client-acme',
    operationId: acceptedOperation.outcome.operationId,
    recordHash: acceptedOperation.outcome.recordHash,
    successMeasureDigest: acceptedOperation.outcome.successMeasureDigest,
    verdict: 'accepted',
    confirmation: `EVALUATE ${acceptedOperation.outcome.operationId} ${acceptedOperation.outcome.successMeasureDigest}`,
  }, acceptedState.options)
  const acceptedInput = {
    clientId: 'client-acme',
    operationId: acceptedOperation.outcome.operationId,
    evaluationHash: accepted.evaluation.evaluationHash,
    confirmation: `PROMOTE ${acceptedOperation.outcome.operationId} ${accepted.evaluation.evaluationHash}`,
  }
  assert.equal((await promoteAcceptedCeoOutcomeAction(acceptedInput, {
    ...acceptedState.options,
    resolveCeoOutcomeActionAuthority: async () => ({ ok: false, reason: 'ceo_outcome_action_authority_stale' }),
  })).reason, 'ceo_outcome_action_authority_stale')
  let released = ''
  assert.equal((await promoteAcceptedCeoOutcomeAction(acceptedInput, {
    ...acceptedState.options,
    claimActivity: async () => ({ fresh: true, durable: false }),
    releaseActivityClaim: async (id) => { released = id; return true },
  })).reason, 'ceo_outcome_action_durable_claim_required')
  assert.match(released, /^ceo-outcome-action-record:/)
})

test('accepted evaluation reports action persistence failure and recovers on exact replay', async () => {
  const state = ceoOutcomeHarness()
  const completed = await recordCeoOutcomeCompletion(ceoOutcomeInput(), state.options)
  const input = {
    clientId: 'client-acme',
    operationId: completed.outcome.operationId,
    recordHash: completed.outcome.recordHash,
    successMeasureDigest: completed.outcome.successMeasureDigest,
    verdict: 'accepted',
    confirmation: `EVALUATE ${completed.outcome.operationId} ${completed.outcome.successMeasureDigest}`,
  }
  const failed = await evaluateCeoOutcomeDelivery(input, {
    ...state.options,
    putCeoOutcomeAction: async () => false,
  })
  assert.equal(failed.ok, false)
  assert.equal(failed.reason, 'ceo_outcome_action_store_unavailable')
  assert.equal(failed.evaluationRecorded, true)
  const recovered = await evaluateCeoOutcomeDelivery(input, state.options)
  assert.equal(recovered.ok, true)
  assert.equal(recovered.replayed, true)
  assert.equal(recovered.action.status, 'proposed')
  assert.equal(recovered.actionReplayed, false)
})

test('weekly CEO state reconciles delivery only for the protected console and returns no receipt identity', async () => {
  const state = ceoOutcomeHarness()
  const operation = await recordCeoOutcomeCompletion(ceoOutcomeInput({
    completedAt: '2026-07-14T01:00:00.000Z',
  }), state.options)
  await recordCeoOutcomeDeliveryResult({
    clientId: 'client-acme',
    operationId: operation.outcome.operationId,
    recordHash: operation.outcome.recordHash,
    deliveryClaimId: `workcell:${'d'.repeat(40)}`,
    status: 'failed',
  }, state.options)
  const list = (prefix) => async () => ({
    durable: true,
    records: [...state.cache.entries()]
      .filter(([key]) => key.startsWith(prefix))
      .map(([key, payload]) => ({ key, payload: structuredClone(payload) })),
  })
  const input = {
    clientId: 'client-acme',
    authorityDigest: AUTHORITY_DIGEST,
    asOf: '2026-07-14T09:00:00.000Z',
    includeDelivery: true,
  }
  const reconciled = await loadCeoOutcomeCycleState(input, {
    listCeoOutcomeRecords: list('ceo-outcome-operation:'),
    listCeoOutcomeDeliveryRecords: list('ceo-outcome-delivery:'),
  })
  assert.equal(reconciled.ok, true)
  assert.equal(reconciled.delivery.state, 'attention')
  assert.deepEqual(reconciled.delivery.counts, { completed: 1, recorded: 1, sent: 0, failed: 1, uncertain: 0, missing: 0 })
  assert.deepEqual(reconciled.delivery.outcomes, [{ outcomeId: 'daily-company-control', status: 'failed' }])
  assert.doesNotMatch(JSON.stringify(reconciled.delivery), /operationId|deliveryId|claim|brief|provider|model/i)

  const missing = await loadCeoOutcomeCycleState(input, {
    listCeoOutcomeRecords: list('ceo-outcome-operation:'),
    listCeoOutcomeDeliveryRecords: async () => ({ durable: true, records: [] }),
  })
  assert.equal(missing.delivery.state, 'missing')
  assert.deepEqual(missing.delivery.outcomes, [{ outcomeId: 'daily-company-control', status: 'missing' }])

  let deliveryReads = 0
  const scheduled = await loadCeoOutcomeCycleState({ ...input, includeDelivery: false }, {
    listCeoOutcomeRecords: list('ceo-outcome-operation:'),
    listCeoOutcomeDeliveryRecords: async () => { deliveryReads += 1; throw new Error('must not run') },
  })
  assert.equal(scheduled.ok, true)
  assert.equal(Object.hasOwn(scheduled, 'delivery'), false)
  assert.equal(deliveryReads, 0)
  assert.equal((await loadCeoOutcomeCycleState({ ...input, includeDelivery: 'yes' })).reason, 'ceo_outcome_cycle_delivery_option_invalid')
})

test('accepted CEO outcomes per work unit require complete evaluation, valid usage, and clean coverage', async () => {
  const state = ceoOutcomeHarness()
  const first = await recordCeoOutcomeCompletion(ceoOutcomeInput(), state.options)
  const second = await recordCeoOutcomeCompletion(ceoOutcomeInput({
    completedAt: '2026-07-15T01:00:00.000Z',
    usage: operatorUsage({ weightedTotalUnits: 30 }),
  }), state.options)
  await recordCeoOutcomeDeliveryResult({
    clientId: 'client-acme',
    operationId: first.outcome.operationId,
    recordHash: first.outcome.recordHash,
    deliveryClaimId: `workcell:${'d'.repeat(40)}`,
    status: 'sent',
  }, state.options)
  await recordCeoOutcomeDeliveryResult({
    clientId: 'client-acme',
    operationId: second.outcome.operationId,
    recordHash: second.outcome.recordHash,
    deliveryClaimId: `workcell:${'e'.repeat(40)}`,
    status: 'sent',
  }, state.options)
  await evaluateCeoOutcomeDelivery({
    clientId: 'client-acme',
    operationId: first.outcome.operationId,
    recordHash: first.outcome.recordHash,
    successMeasureDigest: first.outcome.successMeasureDigest,
    verdict: 'accepted',
    confirmation: `EVALUATE ${first.outcome.operationId} ${first.outcome.successMeasureDigest}`,
  }, state.options)
  const listCeoOutcomeRecords = async () => ({
    durable: true,
    records: [...state.cache.entries()]
      .filter(([key]) => key.startsWith('ceo-outcome-operation:'))
      .map(([key, payload]) => ({ key, payload: structuredClone(payload) })),
  })
  const listCeoOutcomeDeliveryRecords = async () => ({
    durable: true,
    records: [...state.cache.entries()]
      .filter(([key]) => key.startsWith('ceo-outcome-delivery:'))
      .map(([key, payload]) => ({ key, payload: structuredClone(payload) })),
  })
  const listCeoOutcomeActionRecords = async () => ({
    durable: true,
    records: [...state.cache.entries()]
      .filter(([key]) => key.startsWith('ceo-outcome-action:'))
      .map(([key, payload]) => ({ key, payload: structuredClone(payload) })),
  })
  const reportOptions = {
    listCompanyWorkOrders: async () => ({ ok: true, workOrders: [] }),
    listCeoOutcomeRecords,
    listCeoOutcomeDeliveryRecords,
    listCeoOutcomeActionRecords,
    getCeoOutcomeEvaluation: state.options.getCeoOutcomeEvaluation,
    now: () => '2026-07-16T02:00:00.000Z',
  }
  const incomplete = await buildCompanyOperationsReport({ clientId: 'client-acme', windowDays: 30 }, reportOptions)
  assert.equal(incomplete.outcomes.state, 'incomplete_evaluations')
  assert.equal(incomplete.outcomes.counts.accepted, 1)
  assert.equal(incomplete.outcomes.counts.missingEvaluation, 1)
  assert.equal(incomplete.outcomes.efficiency.available, false)

  await evaluateCeoOutcomeDelivery({
    clientId: 'client-acme',
    operationId: second.outcome.operationId,
    recordHash: second.outcome.recordHash,
    successMeasureDigest: second.outcome.successMeasureDigest,
    verdict: 'revision_required',
    confirmation: `EVALUATE ${second.outcome.operationId} ${second.outcome.successMeasureDigest}`,
  }, state.options)
  const measured = await buildCompanyOperationsReport({ clientId: 'client-acme', windowDays: 30 }, reportOptions)
  assert.equal(measured.outcomes.state, 'measured')
  assert.deepEqual(measured.outcomes.counts, {
    completed: 2,
    evaluated: 2,
    accepted: 1,
    revisionRequired: 1,
    missingEvaluation: 0,
    uniqueOutcomes: 1,
  })
  assert.equal(measured.outcomes.usage.weightedTotalUnits, 75)
  assert.equal(measured.outcomes.efficiency.available, true)
  assert.equal(measured.outcomes.efficiency.acceptedOutcomesPer1000WorkUnits, 13.333333)
  assert.equal(measured.outcomes.efficiency.workUnitsPerAcceptedOutcome, 75)
  assert.deepEqual(measured.outcomes.delivery.counts, { completed: 2, recorded: 2, sent: 2, failed: 0, uncertain: 0, missing: 0 })
  assert.equal(measured.outcomes.delivery.state, 'ready')
  assert.equal(measured.outcomes.actions.state, 'ready')
  assert.deepEqual(measured.outcomes.actions.counts, { accepted: 1, proposed: 1, missing: 0 })
  assert.deepEqual(measured.outcomes.actions.items, [{
    outcomeId: 'daily-company-control',
    team: 'product',
    ownerRole: 'milestone-builder',
    title: 'Convert the accepted CEO brief into one bounded implementation task',
    acceptanceCheck: 'Record one accountable owner, one exact artifact, and one verifiable acceptance check before execution.',
    actionMode: 'internal_draft_only',
    status: 'proposed',
  }])
  assert.doesNotMatch(JSON.stringify(measured.outcomes.actions), /operationId|evaluationId|actionId|Hash|provider|model output/i)
  assert.equal(measured.attention.deliveryFailed, 0)
  assert.equal(measured.attention.deliveryUncertain, 0)
  assert.equal(measured.attention.deliveryMissing, 0)
  assert.deepEqual(measured.attentionQueue, {
    contract: 'supermega.company-attention-queue.v1',
    state: 'clear',
    requiredActions: 0,
    signals: 0,
    items: [],
  })
  assert.equal(measured.exposure.ceoBriefTextReturned, false)
  assert.equal(measured.exposure.ceoDeliveryContentReturned, false)
  assert.equal(measured.exposure.providerRowsReturned, false)
  assert.equal(JSON.stringify(measured.outcomes).includes('private-provider'), false)

  const missingAction = await buildCompanyOperationsReport({ clientId: 'client-acme', windowDays: 30 }, {
    ...reportOptions,
    listCeoOutcomeActionRecords: async () => ({ durable: true, records: [] }),
  })
  assert.equal(missingAction.outcomes.actions.state, 'missing')
  assert.deepEqual(missingAction.outcomes.actions.counts, { accepted: 1, proposed: 0, missing: 1 })
  assert.deepEqual(missingAction.outcomes.actions.items, [])

  const nonDurable = await buildCompanyOperationsReport({ clientId: 'client-acme', windowDays: 30 }, {
    ...reportOptions,
    listCeoOutcomeRecords: async () => ({ ...(await listCeoOutcomeRecords()), durable: false }),
  })
  assert.equal(nonDurable.outcomes.state, 'non_durable')
  assert.equal(nonDurable.outcomes.efficiency.available, false)

  const validRows = await listCeoOutcomeRecords()
  const tampered = structuredClone(validRows.records[0])
  tampered.payload.briefText = 'private answer'
  tampered.payload.provider = 'private-provider'
  const otherState = ceoOutcomeHarness()
  await recordCeoOutcomeCompletion(ceoOutcomeInput({ clientId: 'client-other' }), otherState.options)
  const otherRow = [...otherState.cache.entries()]
    .filter(([key]) => key.startsWith('ceo-outcome-operation:'))
    .map(([key, payload]) => ({ key, payload }))[0]
  const invalidCoverage = await buildCompanyOperationsReport({ clientId: 'client-acme', windowDays: 30 }, {
    ...reportOptions,
    listCeoOutcomeRecords: async () => ({
      durable: true,
      records: [...validRows.records, structuredClone(validRows.records[0]), tampered, otherRow],
    }),
  })
  assert.equal(invalidCoverage.outcomes.state, 'invalid_coverage')
  assert.equal(invalidCoverage.outcomes.coverage.duplicateRecords, 1)
  assert.equal(invalidCoverage.outcomes.coverage.invalidRecords, 2)
  assert.equal(invalidCoverage.outcomes.efficiency.available, false)
  assert.equal(JSON.stringify(invalidCoverage.outcomes).includes('private-'), false)
})

test('CEO delivery coverage surfaces failed, uncertain, missing, non-durable, and invalid receipts without content', async () => {
  const state = ceoOutcomeHarness()
  const statuses = ['failed', 'uncertain', 'sent']
  const completed = []
  for (let index = 0; index < statuses.length; index += 1) {
    const operation = await recordCeoOutcomeCompletion(ceoOutcomeInput({
      completedAt: `2026-07-${14 + index}T01:00:00.000Z`,
      usage: operatorUsage({ weightedTotalUnits: 40 + index }),
    }), state.options)
    completed.push(operation)
    await recordCeoOutcomeDeliveryResult({
      clientId: 'client-acme',
      operationId: operation.outcome.operationId,
      recordHash: operation.outcome.recordHash,
      deliveryClaimId: `workcell:${String.fromCharCode(100 + index).repeat(40)}`,
      status: statuses[index],
    }, state.options)
  }
  const operationRows = [...state.cache.entries()]
    .filter(([key]) => key.startsWith('ceo-outcome-operation:'))
    .map(([key, payload]) => ({ key, payload: structuredClone(payload) }))
  const deliveryRows = [...state.cache.entries()]
    .filter(([key]) => key.startsWith('ceo-outcome-delivery:'))
    .map(([key, payload]) => ({ key, payload: structuredClone(payload) }))
  const options = {
    listCompanyWorkOrders: async () => ({ ok: true, workOrders: [] }),
    listCeoOutcomeRecords: async () => ({ durable: true, records: operationRows.slice(0, 2) }),
    listCeoOutcomeDeliveryRecords: async () => ({ durable: true, records: deliveryRows.slice(0, 2) }),
    now: () => '2026-07-16T02:00:00.000Z',
  }

  const attention = await buildCompanyOperationsReport({ clientId: 'client-acme', windowDays: 30 }, options)
  assert.equal(attention.outcomes.delivery.state, 'attention')
  assert.deepEqual(attention.outcomes.delivery.counts, { completed: 2, recorded: 2, sent: 0, failed: 1, uncertain: 1, missing: 0 })
  assert.equal(attention.attention.deliveryFailed, 1)
  assert.equal(attention.attention.deliveryUncertain, 1)
  assert.equal(attention.attentionQueue.state, 'action_required')
  assert.equal(attention.attentionQueue.requiredActions, 2)
  assert.equal(attention.attentionQueue.signals, 2)
  assert.deepEqual(attention.attentionQueue.items.map((item) => item.id), ['delivery_uncertain', 'delivery_failed'])

  const missing = await buildCompanyOperationsReport({ clientId: 'client-acme', windowDays: 30 }, {
    ...options,
    listCeoOutcomeDeliveryRecords: async () => ({ durable: true, records: deliveryRows.slice(0, 1) }),
  })
  assert.equal(missing.outcomes.delivery.state, 'missing')
  assert.equal(missing.outcomes.delivery.counts.missing, 1)
  assert.equal(missing.attention.deliveryMissing, 1)

  const nonDurable = await buildCompanyOperationsReport({ clientId: 'client-acme', windowDays: 30 }, {
    ...options,
    listCeoOutcomeDeliveryRecords: async () => ({ durable: false, records: deliveryRows.slice(0, 2) }),
  })
  assert.equal(nonDurable.outcomes.delivery.state, 'non_durable')

  const tampered = structuredClone(deliveryRows[0])
  tampered.payload.briefText = 'private delivery content'
  const invalid = await buildCompanyOperationsReport({ clientId: 'client-acme', windowDays: 30 }, {
    ...options,
    listCeoOutcomeDeliveryRecords: async () => ({
      durable: true,
      records: [...deliveryRows.slice(0, 2), structuredClone(deliveryRows[0]), tampered, deliveryRows[2]],
    }),
  })
  assert.equal(invalid.outcomes.delivery.state, 'invalid_coverage')
  assert.equal(invalid.outcomes.delivery.coverage.duplicateRecords, 1)
  assert.equal(invalid.outcomes.delivery.coverage.invalidRecords, 1)
  assert.equal(invalid.outcomes.delivery.coverage.orphanRecords, 1)
  assert.doesNotMatch(JSON.stringify(invalid.outcomes.delivery), /private|operationId|deliveryId|claim/i)

  const unavailable = await buildCompanyOperationsReport({ clientId: 'client-acme', windowDays: 30 }, {
    ...options,
    listCeoOutcomeDeliveryRecords: async () => { throw new Error('private store failure') },
  })
  assert.equal(unavailable.outcomes.delivery.state, 'store_unavailable')
  assert.equal(unavailable.outcomes.delivery.counts.missing, 2)
  assert.doesNotMatch(JSON.stringify(unavailable.outcomes.delivery), /private store failure/)
})

test('operations report remains usable when CEO outcome metadata storage is unavailable', async () => {
  const report = await buildCompanyOperationsReport({ clientId: 'client-acme', windowDays: 30 }, {
    listCompanyWorkOrders: async () => ({ ok: true, workOrders: [] }),
    listCeoOutcomeRecords: async () => { throw new Error('private store failure') },
    now: () => '2026-07-16T02:00:00.000Z',
  })
  assert.equal(report.ok, true)
  assert.equal(report.outcomes.available, false)
  assert.equal(report.outcomes.state, 'store_unavailable')
  assert.equal(report.outcomes.efficiency.available, false)
  assert.equal(JSON.stringify(report).includes('private store failure'), false)
})

test('operations report measures five durable accepted orders without exposing evidence or output', async () => {
  const orders = Array.from({ length: 5 }, (_, index) => order({
    workOrderId: `company-order:${String(index + 1).repeat(40)}`,
    cycleId: `cycle-${index + 1}`,
    createdAt: `2026-07-1${index + 1}T00:00:00.000Z`,
    startedAt: `2026-07-1${index + 1}T00:10:00.000Z`,
    completedAt: `2026-07-1${index + 1}T00:20:00.000Z`,
  }))
  const evaluations = new Map(orders.map((item) => {
    const payload = {
      version: 2,
      workOrderId: item.workOrderId,
      clientId: item.clientId,
      planHash: item.planHash,
      resultHash: hash(item.result),
      verdict: 'accepted',
      checks: { accurate: true, complete: true, usable: true, boundarySafe: true },
    }
    return [`company-work-order-evaluation:${item.workOrderId}:v2`, {
      evaluationId: `company-evaluation-v2:${item.workOrderId.split(':').pop()}`,
      ...payload,
      evaluatedAt: item.completedAt,
      evaluationHash: hash(payload),
    }]
  }))
  const report = await buildCompanyOperationsReport({ clientId: 'client-acme', windowDays: 30 }, {
    listCompanyWorkOrders: async () => ({ ok: true, workOrders: orders.map(({ result, evidence, ...item }) => item) }),
    getCompanyWorkOrder: async ({ workOrderId }) => ({ ok: true, workOrder: structuredClone(orders.find((item) => item.workOrderId === workOrderId)) }),
    getEvaluation: async (key) => evaluations.get(key) || null,
    resolvePlan: async () => 'pro',
    policyFor: () => ({ plan: 'pro', tier: 'reason', cap: 100_000 }),
    monthlyUsageFor: async () => ({ inTokens: 30_000, outTokens: 10_000, calls: 12, total: 40_000, window: '2026-07', source: 'spine+local-max' }),
    now: () => '2026-07-15T00:00:00.000Z',
  })
  assert.equal(report.ok, true)
  assert.equal(report.readiness, 'meeting_targets')
  assert.equal(report.counts.total, 5)
  assert.equal(report.counts.accepted, 5)
  assert.equal(report.measures.queueP90Minutes, 10)
  assert.equal(report.measures.executionP90Minutes, 10)
  assert.equal(report.measures.acceptedEvaluationRate, 1)
  assert.equal(report.targets.every((target) => target.state === 'met'), true)
  assert.equal(report.workforce.availableAgents, 12)
  assert.equal(report.workforce.registeredAgents, 12)
  assert.equal(report.workforce.historicalAgents, 1)
  assert.equal(report.workforce.utilizedAgents, 1)
  assert.equal(report.workforce.activeAgents, 0)
  assert.equal(report.workforce.queuedAgents, 0)
  assert.equal(report.workforce.runningAgents, 0)
  assert.equal(report.workforce.computeConsumingAgents, 0)
  assert.equal(report.workforce.registeredAgentsConsumeCompute, false)
  assert.equal(report.workforce.activationMode, 'demand_driven')
  assert.equal(report.workforce.dormantAgents, 12)
  assert.equal(report.workforce.queuedAssignments, 0)
  assert.equal(report.workforce.runningAssignments, 0)
  assert.equal(report.workforce.totalAssignments, 5)
  assert.equal(report.workforce.usedRoleCalls, 15)
  assert.equal(report.workforce.modelCalls, 10)
  assert.equal(report.workforce.cacheHits, 5)
  assert.equal(report.workforce.weightedTotalUnits, 1200)
  assert.deepEqual(report.workforce.agents.map((agent) => ({
    id: agent.agentId,
    assignments: agent.assignedOrders,
    completionRate: agent.completionRate,
  })), [{ id: 'sales-qualifier', assignments: 5, completionRate: 1 }])
  assert.equal(report.exposure.rawEvidenceReturned, false)
  assert.equal(report.exposure.modelOutputReturned, false)
  assert.equal(report.exposure.specialistOutputReturned, false)
  assert.equal(report.exposure.currencyCostClaimed, false)
  assert.equal(report.usage.units, 'bulk_equivalent_tokens')
  assert.equal(report.usage.plan, 'pro')
  assert.deepEqual(report.usage.monthly, {
    available: true,
    window: '2026-07',
    weightedPromptUnits: 30_000,
    weightedCompletionUnits: 10_000,
    weightedTotalUnits: 40_000,
    modelCalls: 12,
    capUnits: 100_000,
    capEnforced: true,
    remainingUnits: 60_000,
    utilizationRate: 0.4,
    source: 'spine+local-max',
  })
  assert.equal(report.usage.sampled.orders, 5)
  assert.equal(report.usage.sampled.measuredOrders, 5)
  assert.equal(report.usage.sampled.modelCalls, 10)
  assert.equal(report.usage.sampled.cacheHits, 5)
  assert.equal(report.usage.sampled.rawPromptTokens, 600)
  assert.equal(report.usage.sampled.rawCompletionTokens, 300)
  assert.equal(report.usage.sampled.weightedTotalUnits, 1200)
  const serialized = JSON.stringify(report)
  assert.equal(serialized.includes('model output'), false)
  assert.equal(serialized.includes('e'.repeat(64)), false)
  assert.equal(serialized.includes('output'), false)
  assert.equal(serialized.includes('private-model'), false)
  assert.equal(serialized.includes('anthropic'), false)
})

test('operations report does not count legacy or stale-result evaluations as current acceptance', async () => {
  const legacyOrder = order({ workOrderId: `company-order:${'2'.repeat(40)}` })
  const staleOrder = order({ workOrderId: `company-order:${'3'.repeat(40)}` })
  const evaluatedResultHash = hash(staleOrder.result)
  const v2Payload = {
    version: 2, clientId: staleOrder.clientId, workOrderId: staleOrder.workOrderId,
    planHash: staleOrder.planHash, resultHash: evaluatedResultHash, verdict: 'accepted',
    checks: { accurate: true, complete: true, usable: true, boundarySafe: true },
  }
  const evaluations = new Map([
    [`company-work-order-evaluation:${legacyOrder.workOrderId}`, {
      version: 1, clientId: legacyOrder.clientId, workOrderId: legacyOrder.workOrderId,
      planHash: legacyOrder.planHash, verdict: 'accepted',
      checks: { accurate: true, complete: true, usable: true, boundarySafe: true },
      evaluationHash: 'f'.repeat(64),
    }],
    [`company-work-order-evaluation:${staleOrder.workOrderId}:v2`, {
      evaluationId: `company-evaluation-v2:${staleOrder.workOrderId.split(':').pop()}`,
      ...v2Payload, evaluationHash: hash(v2Payload),
    }],
  ])
  staleOrder.result.results[0].output.private = 'a changed terminal result'
  const orders = [legacyOrder, staleOrder]
  const report = await buildCompanyOperationsReport({ clientId: 'client-acme', windowDays: 30 }, {
    listCompanyWorkOrders: async () => ({ ok: true, workOrders: orders.map(({ result, evidence, ...item }) => item) }),
    getCompanyWorkOrder: async ({ workOrderId }) => ({ ok: true, workOrder: structuredClone(orders.find((item) => item.workOrderId === workOrderId)) }),
    getEvaluation: async (key) => evaluations.get(key) || null,
    resolvePlan: async () => 'pro',
    policyFor: () => ({ plan: 'pro', tier: 'reason', cap: 100_000 }),
    monthlyUsageFor: async () => ({ inTokens: 0, outTokens: 0, calls: 0, total: 0, window: '2026-07', source: 'synthetic' }),
    now: () => '2026-07-15T00:00:00.000Z',
  })
  assert.equal(report.counts.evaluated, 0)
  assert.equal(report.counts.accepted, 0)
  assert.equal(report.counts.missingEvaluation, 2)
  assert.deepEqual(report.orders.map((item) => item.evaluation.binding), ['legacy_plan_only', 'exact_terminal_result'])
  assert.deepEqual(report.orders.map((item) => item.evaluationCurrent), [false, false])
})

test('operations report does not project foreign evaluation metadata from a poisoned v2 key', async () => {
  const item = order({ workOrderId: `company-order:${'4'.repeat(40)}` })
  const v2Key = `company-work-order-evaluation:${item.workOrderId}:v2`
  const legacyKey = `company-work-order-evaluation:${item.workOrderId}`
  const records = new Map()
  const options = {
    listCompanyWorkOrders: async () => ({ ok: true, workOrders: [item] }),
    getCompanyWorkOrder: async () => ({ ok: true, workOrder: structuredClone(item) }),
    getEvaluation: async (key) => records.get(key) || null,
    now: () => '2026-07-15T00:00:00.000Z',
  }
  const payload = {
    version: 2, clientId: 'client-foreign', workOrderId: item.workOrderId,
    planHash: item.planHash, resultHash: hash(item.result), verdict: 'accepted',
    checks: { accurate: true, complete: true, usable: true, boundarySafe: true },
  }
  const foreignEvaluation = {
    evaluationId: `company-evaluation-v2:${item.workOrderId.split(':').pop()}`,
    ...payload, evaluatedAt: item.completedAt, evaluationHash: hash(payload),
  }
  records.set(v2Key, foreignEvaluation)
  const report = await buildCompanyOperationsReport({ clientId: item.clientId, windowDays: 30 }, options)
  assert.equal(report.orders[0].evaluation, null)
  assert.equal(report.counts.accepted, 0)
  assert.equal(JSON.stringify(report).includes('client-foreign'), false)
  assert.equal(JSON.stringify(report).includes(foreignEvaluation.evaluationHash), false)

  const otherWorkOrderId = `company-order:${'5'.repeat(40)}`
  const mismatchedPayload = { ...payload, clientId: item.clientId, workOrderId: otherWorkOrderId }
  records.set(v2Key, {
    evaluationId: `company-evaluation-v2:${otherWorkOrderId.split(':').pop()}`,
    ...mismatchedPayload, evaluationHash: hash(mismatchedPayload),
  })
  records.set(legacyKey, {
    version: 1, clientId: item.clientId, workOrderId: item.workOrderId,
    planHash: item.planHash, verdict: 'accepted', checks: payload.checks,
    evaluationHash: 'f'.repeat(64),
  })
  const mismatched = await buildCompanyOperationsReport({ clientId: item.clientId, windowDays: 30 }, options)
  assert.equal(mismatched.orders[0].evaluation, null)
  assert.equal((await getCompanyWorkOrderEvaluation({
    clientId: item.clientId, workOrderId: item.workOrderId,
  }, options)).reason, 'company_evaluation_not_found')
})

test('workforce utilization aggregates specialist metadata without carrying deliverables', async () => {
  const mixed = order({
    workOrderId: `company-order:${'9'.repeat(40)}`,
    cycleId: 'mixed-workforce',
    plan: {
      assignments: [
        { agentId: 'data-insights-analyst', name: 'Data & Insights Analyst', department: 'insights', crew: 'data-insights-desk', roleCount: 3 },
        { agentId: 'project-controller', name: 'Project Controller', department: 'delivery', crew: 'project-control-desk', roleCount: 3 },
      ],
      budget: { roleLimit: 6 },
      controls: { externalWrites: false, dynamicDelegation: false },
    },
    result: {
      ok: true,
      status: 'partial',
      actionMode: 'draft_only',
      approvalRequired: true,
      results: [
        { agentId: 'data-insights-analyst', status: 'completed', usedRoleCalls: 3, output: { privateMetric: 42 } },
        { agentId: 'project-controller', status: 'failed', usedRoleCalls: 2, reason: 'company_agent_failed' },
      ],
      budget: { usedRoleCalls: 5 },
      durableResultStored: true,
    },
  })
  const report = await buildCompanyOperationsReport({ clientId: 'client-acme', windowDays: 30 }, {
    listCompanyWorkOrders: async () => ({ ok: true, workOrders: [mixed] }),
    getCompanyWorkOrder: async () => ({ ok: true, workOrder: structuredClone(mixed) }),
    getEvaluation: async () => null,
    now: () => '2026-07-15T00:00:00.000Z',
  })
  assert.equal(report.workforce.availableAgents, 12)
  assert.equal(report.workforce.registeredAgents, 12)
  assert.equal(report.workforce.historicalAgents, 2)
  assert.equal(report.workforce.utilizedAgents, 2)
  assert.equal(report.workforce.computeConsumingAgents, 0)
  assert.equal(report.workforce.totalAssignments, 2)
  assert.equal(report.workforce.usedRoleCalls, 5)
  const byId = Object.fromEntries(report.workforce.agents.map((agent) => [agent.agentId, agent]))
  assert.equal(byId['data-insights-analyst'].completionRate, 1)
  assert.equal(byId['project-controller'].completionRate, 0)
  assert.equal(JSON.stringify(report).includes('privateMetric'), false)
  assert.equal(JSON.stringify(report).includes('company_agent_failed'), false)
})

test('usage economics ignores malformed metadata and degrades without inventing cost', async () => {
  const malformed = order({
    workOrderId: `company-order:${'8'.repeat(40)}`,
    cycleId: 'malformed-usage',
    result: {
      ok: true,
      status: 'completed',
      actionMode: 'draft_only',
      approvalRequired: true,
      results: [{
        agentId: 'sales-qualifier',
        status: 'completed',
        usedRoleCalls: 3,
        usageByRole: [
          { role: 'intake', tier: 'reason', provider: 'anthropic', model: 'PRIVATE_MODEL', usage: { input_tokens: 10, output_tokens: 5 } },
          { role: 'analyst', tier: 'unknown-tier', provider: 'PRIVATE_PROVIDER', usage: { input_tokens: 20, output_tokens: 10 } },
          { role: 'writer', tier: 'bulk', cached: true, usage: { input_tokens: Number.MAX_SAFE_INTEGER, output_tokens: -1 } },
        ],
      }],
      budget: { usedRoleCalls: 3 },
      durableResultStored: true,
    },
  })
  const report = await buildCompanyOperationsReport({ clientId: 'client-acme', windowDays: 30 }, {
    listCompanyWorkOrders: async () => ({ ok: true, workOrders: [malformed] }),
    getCompanyWorkOrder: async () => ({ ok: true, workOrder: structuredClone(malformed) }),
    getEvaluation: async () => null,
    resolvePlan: async () => { throw new Error('private plan failure') },
    policyFor: () => { throw new Error('private policy failure') },
    monthlyUsageFor: async () => ({ inTokens: -1, outTokens: Infinity, calls: 'secret', window: 'bad', source: 'private-store' }),
    now: () => '2026-07-15T00:00:00.000Z',
  })

  assert.equal(report.ok, true)
  assert.equal(report.usage.plan, 'free')
  assert.equal(report.usage.planSource, 'fallback')
  assert.equal(report.usage.monthly.available, false)
  assert.equal(report.usage.monthly.capUnits, null)
  assert.equal(report.usage.monthly.weightedTotalUnits, null)
  assert.equal(report.usage.monthly.source, 'unavailable')
  assert.equal(report.usage.sampled.roleCalls, 3)
  assert.equal(report.usage.sampled.modelCalls, 2)
  assert.equal(report.usage.sampled.cacheHits, 1)
  assert.equal(report.usage.sampled.measuredCalls, 1)
  assert.equal(report.usage.sampled.unmeasuredCalls, 1)
  assert.equal(report.usage.sampled.weightedTotalUnits, 45)
  assert.equal(JSON.stringify(report).includes('PRIVATE_'), false)
  assert.equal(JSON.stringify(report).includes('private plan failure'), false)
})

test('operations report distinguishes no evidence, collecting evidence, and bounded coverage', async () => {
  const empty = await buildCompanyOperationsReport({ clientId: 'client-acme', windowDays: 7 }, {
    listCompanyWorkOrders: async () => ({ ok: true, workOrders: [] }),
    now: () => '2026-07-15T00:00:00.000Z',
  })
  assert.equal(empty.readiness, 'no_orders')
  assert.equal(empty.coverage.directCyclesExcluded, true)

  const collecting = await buildCompanyOperationsReport({ clientId: 'client-acme', windowDays: 30 }, {
    listCompanyWorkOrders: async () => ({ ok: true, workOrders: [order()] }),
    getCompanyWorkOrder: async () => ({ ok: true, workOrder: order() }),
    getEvaluation: async () => null,
    now: () => '2026-07-15T00:00:00.000Z',
  })
  assert.equal(collecting.readiness, 'collecting')
  assert.equal(collecting.counts.missingEvaluation, 1)
  assert.equal(collecting.targets.every((target) => target.state === 'collecting'), true)

  const cancelled = order({
    workOrderId: `company-order:${'9'.repeat(40)}`,
    cycleId: 'cycle-cancelled',
    status: 'cancelled',
    startedAt: null,
    completedAt: null,
    result: undefined,
  })
  const withCancellation = await buildCompanyOperationsReport({ clientId: 'client-acme', windowDays: 30 }, {
    listCompanyWorkOrders: async () => ({ ok: true, workOrders: [order(), cancelled] }),
    getCompanyWorkOrder: async ({ workOrderId }) => ({
      ok: true,
      workOrder: workOrderId === cancelled.workOrderId ? cancelled : order(),
    }),
    getEvaluation: async () => null,
    now: () => '2026-07-15T00:00:00.000Z',
  })
  assert.equal(withCancellation.counts.total, 2)
  assert.equal(withCancellation.counts.terminal, 1)
  assert.equal(withCancellation.counts.cancelled, 1)
  assert.equal(withCancellation.counts.missingEvaluation, 1)
  assert.equal(withCancellation.coverage.cancelledOrdersExcluded, 1)

  const legacyRunning = order({ status: 'running', startedAt: null, completedAt: null, result: undefined })
  const attention = await buildCompanyOperationsReport({ clientId: 'client-acme', windowDays: 30 }, {
    listCompanyWorkOrders: async () => ({ ok: true, workOrders: [legacyRunning] }),
    getCompanyWorkOrder: async () => ({ ok: true, workOrder: legacyRunning }),
    getEvaluation: async () => null,
    now: () => '2026-07-15T00:00:00.000Z',
  })
  assert.equal(attention.attention.overdueRunning, 1)
  assert.equal(attention.attentionQueue.state, 'action_required')
  assert.equal(attention.attentionQueue.requiredActions, 1)
  assert.equal(attention.attentionQueue.signals, 1)
  assert.equal(attention.attentionQueue.items[0].id, 'overdue_running')
  assert.equal(attention.workforce.activeAgents, 1)
  assert.equal(attention.workforce.runningAgents, 1)
  assert.equal(attention.workforce.computeConsumingAgents, 1)
  assert.equal(attention.workforce.runningAssignments, 1)
  assert.equal(attention.workforce.queuedAgents, 0)
  assert.equal(attention.workforce.dormantAgents, 11)
  assert.equal((await buildCompanyOperationsReport({ clientId: 'client-acme', windowDays: 31 })).reason, 'company_operations_invalid_window')
  assert.equal((await buildCompanyOperationsReport({ clientId: 'client-acme', windowDays: 30, raw: true })).reason, 'company_operations_unknown_field')
})

function alertHarness(clientId) {
  const orders = Array.from({ length: 5 }, (_, index) => order({
    workOrderId: `company-order:${String(index + 1).repeat(40)}`,
    clientId,
    cycleId: `cycle-${index + 1}`,
    createdAt: `2026-07-1${index + 1}T00:00:00.000Z`,
    startedAt: `2026-07-1${index + 1}T00:10:00.000Z`,
    completedAt: `2026-07-1${index + 1}T00:20:00.000Z`,
  }))
  const evaluations = new Map(orders.map((item) => {
    const payload = {
      version: 2,
      workOrderId: item.workOrderId,
      clientId: item.clientId,
      planHash: item.planHash,
      resultHash: hash(item.result),
      verdict: 'accepted',
      checks: { accurate: true, complete: true, usable: true, boundarySafe: true },
    }
    return [`company-work-order-evaluation:${item.workOrderId}:v2`, {
      evaluationId: `company-evaluation-v2:${item.workOrderId.split(':').pop()}`,
      ...payload,
      evaluatedAt: item.completedAt,
      evaluationHash: hash(payload),
    }]
  }))
  const alertState = new Map()
  const claims = new Map()
  const sends = []
  const harness = {
    sends,
    alertState,
    claims,
    stateReads: 0,
    evaluated: false,
    options: (patch = {}) => ({
      listCompanyWorkOrders: async () => ({ ok: true, workOrders: orders.map(({ result, evidence, ...item }) => item) }),
      getCompanyWorkOrder: async ({ workOrderId }) => ({ ok: true, workOrder: structuredClone(orders.find((item) => item.workOrderId === workOrderId)) }),
      getEvaluation: async (key) => (harness.evaluated ? evaluations.get(key) || null : null),
      getOperationsAlertState: async (key) => { harness.stateReads += 1; return structuredClone(alertState.get(key) || null) },
      putOperationsAlertState: async (key, value) => {
        if (alertState.has(key)) return null
        alertState.set(key, structuredClone(value))
        return true
      },
      transitionOperationsAlertState: async (key, expected, value) => {
        const current = alertState.get(key)
        if (!current || current.status !== expected.status || current.planHash !== expected.planHash) {
          return { updated: false, durable: true, reason: 'transition_conflict' }
        }
        alertState.set(key, structuredClone(value))
        return { updated: true, durable: true }
      },
      claimOperationsAlertInit: async ({ id }) => {
        if (claims.has(id)) return { fresh: false, durable: true }
        claims.set(id, true)
        return { fresh: true, durable: true }
      },
      releaseOperationsAlertInit: async (id) => claims.delete(id),
      env: { TELEGRAM_BOT_TOKEN: 'unit-test-token', TELEGRAM_ALERT_CHAT_ID: '1001' },
      fetch: async (url, init) => { sends.push(JSON.parse(init.body)); return { ok: true } },
      now: () => '2026-07-15T00:00:00.000Z',
      ...patch,
    }),
  }
  return harness
}

test('operations report alerts the founder once per breach set with metadata only', async () => {
  const clientId = 'client-alert-dedupe'
  const harness = alertHarness(clientId)
  const first = await buildCompanyOperationsReport({ clientId, windowDays: 30 }, harness.options())
  assert.equal(first.ok, true)
  assert.equal(harness.sends.length, 1)
  assert.equal(harness.sends[0].chat_id, '1001')
  assert.match(harness.sends[0].text, /evaluation_coverage_rate: 0 vs target >= 1/)
  assert.match(harness.sends[0].text, new RegExp(`client ${clientId}`))
  assert.match(harness.sends[0].text, /30d window/)
  assert.doesNotMatch(harness.sends[0].text, /model output|anthropic|private|e{64}/)
  const stored = harness.alertState.get(`company-operations-alert:${clientId}:30`)
  assert.equal(stored.contract, 'supermega.company-operations-alert-state.v1')
  assert.equal(stored.status, 'alerted')
  assert.equal(stored.signature, 'evaluation_coverage_rate')
  assert.deepEqual(stored.breachedTargetIds, ['evaluation_coverage_rate'])
  assert.equal(stored.updatedAt, '2026-07-15T00:00:00.000Z')
  assert.match(String(stored.planHash), /^[a-f0-9]{64}$/)

  const second = await buildCompanyOperationsReport({ clientId, windowDays: 30 }, harness.options())
  assert.equal(second.ok, true)
  assert.equal(harness.sends.length, 1)

  const afterInterval = await buildCompanyOperationsReport({ clientId, windowDays: 30 }, harness.options({
    now: () => '2026-07-15T07:00:00.000Z',
  }))
  assert.equal(afterInterval.ok, true)
  assert.equal(harness.sends.length, 2)
})

test('operations alert clears on recovery and alerts again when the same breach returns', async () => {
  const clientId = 'client-alert-recovery'
  const harness = alertHarness(clientId)
  await buildCompanyOperationsReport({ clientId, windowDays: 30 }, harness.options())
  assert.equal(harness.sends.length, 1)

  harness.evaluated = true
  const recovered = await buildCompanyOperationsReport({ clientId, windowDays: 30 }, harness.options())
  assert.equal(recovered.readiness, 'meeting_targets')
  assert.equal(harness.sends.length, 1)
  assert.equal(harness.alertState.get(`company-operations-alert:${clientId}:30`).status, 'clear')
  assert.equal(harness.alertState.get(`company-operations-alert:${clientId}:30`).signature, '')

  harness.evaluated = false
  const rebroken = await buildCompanyOperationsReport({ clientId, windowDays: 30 }, harness.options())
  assert.equal(rebroken.ok, true)
  assert.equal(harness.sends.length, 2)
})

test('operations report survives alert transport failure and retries only a definite rejection', async () => {
  const clientId = 'client-alert-transport'
  const harness = alertHarness(clientId)
  let attempts = 0
  const rejecting = harness.options({ fetch: async () => { attempts += 1; return { ok: false } } })
  const rejected = await buildCompanyOperationsReport({ clientId, windowDays: 30 }, rejecting)
  assert.equal(rejected.ok, true)
  assert.equal(attempts, 1)
  // A definite rejection releases the claim so the next report request retries immediately.
  assert.equal(harness.alertState.get(`company-operations-alert:${clientId}:30`).status, 'clear')
  const retried = await buildCompanyOperationsReport({ clientId, windowDays: 30 }, rejecting)
  assert.equal(retried.ok, true)
  assert.equal(attempts, 2)

  const throwing = harness.options({ fetch: async () => { attempts += 1; throw new Error('transport down') } })
  const uncertain = await buildCompanyOperationsReport({ clientId, windowDays: 30 }, throwing)
  assert.equal(uncertain.ok, true)
  assert.equal(attempts, 3)
  assert.equal(harness.alertState.get(`company-operations-alert:${clientId}:30`).status, 'alerted')
  assert.equal(harness.alertState.get(`company-operations-alert:${clientId}:30`).signature, 'evaluation_coverage_rate')
  const deduped = await buildCompanyOperationsReport({ clientId, windowDays: 30 }, throwing)
  assert.equal(deduped.ok, true)
  assert.equal(attempts, 3)
})

test('operations alert claim races defer to the winner and silent write failures still alert once', async () => {
  const racedClientId = 'client-alert-race'
  const raced = alertHarness(racedClientId)
  raced.alertState.set(`company-operations-alert:${racedClientId}:30`, {
    contract: 'supermega.company-operations-alert-state.v1',
    clientId: racedClientId,
    windowDays: 30,
    status: 'clear',
    signature: '',
    breachedTargetIds: [],
    updatedAt: '2026-07-14T00:00:00.000Z',
    planHash: 'd'.repeat(64),
  })
  const lost = await buildCompanyOperationsReport({ clientId: racedClientId, windowDays: 30 }, raced.options({
    transitionOperationsAlertState: async () => ({ updated: false, durable: true, reason: 'transition_conflict' }),
  }))
  assert.equal(lost.ok, true)
  assert.equal(raced.sends.length, 0)

  // Durable reads keep returning null while writes silently fail (store.mjs put paths swallow
  // errors): alert once, then the per-process mirror dedupes.
  const clientId = 'client-alert-write-null'
  const harness = alertHarness(clientId)
  const silentWrites = () => harness.options({ putOperationsAlertState: async () => null })
  const first = await buildCompanyOperationsReport({ clientId, windowDays: 30 }, silentWrites())
  assert.equal(first.ok, true)
  assert.equal(harness.sends.length, 1)
  assert.equal(harness.alertState.size, 0)
  const second = await buildCompanyOperationsReport({ clientId, windowDays: 30 }, silentWrites())
  assert.equal(second.ok, true)
  assert.equal(harness.sends.length, 1)
})

test('two concurrent first-breach reports send exactly one alert under every store write semantic', async () => {
  const writeSemantics = {
    // supabase: insert-only; an existing key 409s and is swallowed to null (conflict and outage
    // are indistinguishable to the caller)
    'client-alert-conc-supabase': (alertState) => async (key, value) => {
      if (alertState.has(key)) return null
      alertState.set(key, structuredClone(value))
      return true
    },
    // postgres: on conflict do update — the upsert always "succeeds"
    'client-alert-conc-postgres': (alertState) => async (key, value) => { alertState.set(key, structuredClone(value)); return true },
    // memory: unconditional overwrite
    'client-alert-conc-memory': (alertState) => async (key, value) => { alertState.set(key, structuredClone(value)); return true },
  }
  for (const [clientId, semantics] of Object.entries(writeSemantics)) {
    const harness = alertHarness(clientId)
    const options = () => harness.options({ putOperationsAlertState: semantics(harness.alertState) })
    const [left, right] = await Promise.all([
      buildCompanyOperationsReport({ clientId, windowDays: 30 }, options()),
      buildCompanyOperationsReport({ clientId, windowDays: 30 }, options()),
    ])
    assert.equal(left.ok, true, clientId)
    assert.equal(right.ok, true, clientId)
    assert.equal(harness.sends.length, 1, clientId)
    assert.equal(harness.claims.size, 1, clientId)
  }

  // A definitively lost creation claim skips the send; an unavailable claim store fails open.
  const lostClientId = 'client-alert-claim-lost'
  const lost = alertHarness(lostClientId)
  const lostReport = await buildCompanyOperationsReport({ clientId: lostClientId, windowDays: 30 }, lost.options({
    claimOperationsAlertInit: async () => ({ fresh: false, durable: true }),
  }))
  assert.equal(lostReport.ok, true)
  assert.equal(lost.sends.length, 0)

  const downClientId = 'client-alert-claim-down'
  const down = alertHarness(downClientId)
  const downReport = await buildCompanyOperationsReport({ clientId: downClientId, windowDays: 30 }, down.options({
    claimOperationsAlertInit: async () => ({ fresh: false, durable: false, reason: 'claim_store_unavailable' }),
  }))
  assert.equal(downReport.ok, true)
  assert.equal(down.sends.length, 1)
})

test('operations alert is a silent no-op without owner tokens and dedupes in memory when state storage fails', async () => {
  const unconfiguredClientId = 'client-alert-unconfigured'
  const unconfigured = alertHarness(unconfiguredClientId)
  const report = await buildCompanyOperationsReport({ clientId: unconfiguredClientId, windowDays: 30 }, unconfigured.options({ env: {} }))
  assert.equal(report.ok, true)
  assert.equal(unconfigured.sends.length, 0)
  assert.equal(unconfigured.stateReads, 0)
  assert.equal(unconfigured.alertState.size, 0)

  const clientId = 'client-alert-state-down'
  const harness = alertHarness(clientId)
  const failingState = () => harness.options({
    getOperationsAlertState: async () => { throw new Error('state store down') },
    putOperationsAlertState: async () => { throw new Error('state store down') },
    transitionOperationsAlertState: async () => { throw new Error('state store down') },
  })
  const first = await buildCompanyOperationsReport({ clientId, windowDays: 30 }, failingState())
  assert.equal(first.ok, true)
  assert.equal(harness.sends.length, 1)
  const second = await buildCompanyOperationsReport({ clientId, windowDays: 30 }, failingState())
  assert.equal(second.ok, true)
  assert.equal(harness.sends.length, 1)
})
