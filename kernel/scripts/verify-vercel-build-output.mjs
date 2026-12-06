import { createHash } from 'node:crypto'
import { lstat, readFile } from 'node:fs/promises'
import { resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const digest = (bytes) => createHash('sha256').update(bytes).digest('hex')

async function directory(path, label) {
  const info = await lstat(path).catch(() => null)
  if (!info?.isDirectory() || info.isSymbolicLink()) {
    throw new Error(`missing_${label}`)
  }
}

async function file(path, label) {
  const info = await lstat(path).catch(() => null)
  if (!info?.isFile() || info.isSymbolicLink() || info.size === 0) {
    throw new Error(`missing_${label}`)
  }
  return readFile(path)
}

async function copiedFile(root, output, source, built, label) {
  const sourceBytes = await file(resolve(root, source), `${label}_source`)
  const builtBytes = await file(resolve(output, built), `${label}_built`)
  if (digest(sourceBytes) !== digest(builtBytes)) {
    throw new Error(`mismatched_${label}`)
  }
  return digest(builtBytes)
}

export async function verifyVercelBuildOutput(root = process.cwd()) {
  const output = resolve(root, '.vercel', 'output')
  await directory(output, 'build_output')
  await directory(resolve(output, 'functions'), 'functions')
  await directory(resolve(output, 'functions', 'api'), 'api_functions')
  await directory(resolve(output, 'static'), 'static')

  const config = JSON.parse((await file(resolve(output, 'config.json'), 'build_config')).toString('utf8'))
  if (config.version !== 3) throw new Error('invalid_build_config_version')

  const functions = {}
  for (const route of ['status', 'agent-company']) {
    const name = `api/${route}.mjs`
    const functionRoot = resolve(output, 'functions', 'api', `${route}.func`)
    await directory(functionRoot, `${route}_function`)
    const functionConfig = JSON.parse((await file(
      resolve(functionRoot, '.vc-config.json'),
      `${route}_function_config`,
    )).toString('utf8'))
    if (functionConfig.runtime !== 'nodejs24.x' || functionConfig.handler !== name) {
      throw new Error(`invalid_${route}_function_config`)
    }
    functions[route] = await copiedFile(
      root,
      functionRoot,
      name,
      name,
      `${route}_entry`,
    )
  }

  const pages = {}
  for (const page of ['index.html', 'status.html']) {
    pages[page] = await copiedFile(
      root,
      output,
      `public/${page}`,
      `static/${page}`,
      page.replace('.', '_'),
    )
  }

  return {
    ok: true,
    contract: 'supermega.kernel-prebuilt-output.v1',
    functions,
    pages,
  }
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  try {
    console.log(JSON.stringify(await verifyVercelBuildOutput()))
  } catch (error) {
    console.error(`kernel_build_output_invalid:${error.message}`)
    process.exitCode = 1
  }
}
