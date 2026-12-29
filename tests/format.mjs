// Reference comparison test for the Zig ABI formatter.
// Usage: node tests/format.mjs <path to abitype-format CLI>
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { formatAbi } from 'abitype'
import { formatAbi as formatAbiLegacy } from 'legacy'

const cli = process.argv[2]
assert.ok(cli, 'usage: node tests/format.mjs <path to abitype-format CLI>')

function run(input) {
  const result = spawnSync(cli, [], { input, encoding: 'utf8', timeout: 30_000, maxBuffer: 1 << 26 })
  assert.ifError(result.error)
  return result
}

function accept(label, abi, { expected, indent } = {}) {
  acceptJson(label, JSON.stringify(abi, null, indent), expected)
}

function acceptJson(label, input, expected) {
  const current = formatAbi(JSON.parse(input))
  assert.deepEqual(formatAbiLegacy(JSON.parse(input)), current, `${label}: references disagree`)
  if (expected) assert.deepEqual(current, expected, `${label}: reference differs from expected strings`)
  const { status, stdout, stderr } = run(input)
  assert.equal(stderr, '', `${label}: stderr must be empty`)
  assert.equal(status, 0, `${label}: exit status`)
  assert.equal(stdout, JSON.stringify(current) + "\n", `${label}: CLI differs from references`)
}

function refuse(label, input) {
  const { status, stdout, stderr } = run(input)
  assert.equal(status, 2, `${label}: exit status for ${input.slice(0, 200)}`)
  assert.equal(stdout, '', `${label}: stdout must be empty`)
  assert.match(stderr, /^[A-Za-z][A-Za-z0-9_]*\r?\n?$/, `${label}: stderr must be an error name`)
}

const p = (type, name, extra) => ({ type, name, ...extra })
const fn = (extra) => ({
  type: 'function',
  name: 'f',
  inputs: [],
  outputs: [],
  stateMutability: 'view',
  ...extra,
})
const event = (extra) => ({ type: 'event', name: 'E', inputs: [], ...extra })

// Handwritten pairs: [ABI item, expected signature].
const samples = [
  [
    [
      fn({
        name: 'transfer',
        inputs: [p('address', 'to', { internalType: 'contract IVault' }), p('uint256', 'amount')],
        outputs: [p('bool', '')],
        stateMutability: 'nonpayable',
      }),
      'function transfer(address to, uint256 amount) returns (bool)',
    ],
    [
      fn({
        name: 'transfer',
        inputs: [p('address', ''), { type: 'uint256' }, p('bytes', 'data')],
        stateMutability: 'payable',
      }),
      'function transfer(address, uint256, bytes data) payable',
    ],
    [
      fn({
        name: 'quote',
        inputs: [
          p('tuple[]', 'orders', {
            internalType: 'struct Book.Order[]',
            components: [
              p('uint256', 'id'),
              p('tuple[2]', 'legs', { components: [p('address', 'token'), p('int128[]', '')] }),
            ],
          }),
        ],
        outputs: [
          p('uint256', 'total'),
          p('tuple', '', { components: [p('bool', 'ok'), p('string', '')] }),
        ],
      }),
      'function quote((uint256 id, (address token, int128[])[2] legs)[] orders) view returns (uint256 total, (bool ok, string))',
    ],
    [
      fn({
        name: '_hash$1',
        inputs: [p('bytes32[][3]', 'words')],
        outputs: [p('bytes32', '')],
        stateMutability: 'pure',
      }),
      'function _hash$1(bytes32[][3] words) pure returns (bytes32)',
    ],
    [
      event({
        name: 'Transfer',
        anonymous: false,
        inputs: [
          p('address', 'from', { indexed: true }),
          p('address', 'to', { indexed: true }),
          p('uint256', 'value', { indexed: false }),
        ],
      }),
      'event Transfer(address indexed from, address indexed to, uint256 value)',
    ],
    [
      { type: 'constructor', inputs: [p('address', 'owner')], stateMutability: 'payable' },
      'constructor(address owner) payable',
    ],
    [{ type: 'fallback', stateMutability: 'payable' }, 'fallback() external payable'],
    [{ type: 'receive', stateMutability: 'payable' }, 'receive() external payable'],
  ],
  [
    [
      event({
        name: 'Filled',
        inputs: [
          p('tuple', 'order', { indexed: true, components: [p('uint8', 'kind'), p('bytes', '')] }),
          p('bool', '', { indexed: false }),
        ],
      }),
      'event Filled((uint8 kind, bytes) indexed order, bool)',
    ],
    [
      {
        type: 'error',
        name: 'Denied',
        inputs: [
          p('address', 'who'),
          p('tuple', 'info', { components: [p('uint64', 'code'), p('string', 'reason')] }),
        ],
      },
      'error Denied(address who, (uint64 code, string reason) info)',
    ],
    [{ type: 'error', name: 'Empty', inputs: [] }, 'error Empty()'],
    [{ type: 'constructor', inputs: [], stateMutability: 'nonpayable' }, 'constructor()'],
    [{ type: 'fallback', stateMutability: 'nonpayable' }, 'fallback() external'],
  ],
  [],
]
samples.forEach((pairs, i) =>
  accept(
    `sample ${i}`,
    pairs.map(([item]) => item),
    { expected: pairs.map(([, signature]) => signature) },
  ),
)

// Seeded generator (mulberry32). Arity separates overloads, so no batch repeats a signature.
let state = 0xb855
function random() {
  state = (state + 0x6d2b79f5) | 0
  let t = Math.imul(state ^ (state >>> 15), 1 | state)
  t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t
  return ((t ^ (t >>> 14)) >>> 0) / 2 ** 32
}
const below = (n) => Math.floor(random() * n)
const pick = (values) => values[below(values.length)]
const times = (n, make) => Array.from({ length: n }, (_, i) => make(i))
function shuffle(values) {
  for (let i = values.length - 1; i > 0; i--) {
    const j = below(i + 1)
    ;[values[i], values[j]] = [values[j], values[i]]
  }
  return values
}
const shuffleKeys = (object) => Object.fromEntries(shuffle(Object.entries(object)))

const scalars = [
  'address',
  'bool',
  'string',
  'bytes',
  'bytes1',
  'bytes4',
  'bytes32',
  'uint8',
  'uint96',
  'uint256',
  'int24',
  'int256',
]
const suffixes = ['', '', '', '[]', '[3]', '[][2]', '[4][]']
const seen = new Set()

function parameter(index, depth = 0, extra = {}) {
  const suffix = pick(suffixes)
  const isTuple = depth < 3 && random() < 0.3
  const result = { type: (isTuple ? 'tuple' : pick(scalars)) + suffix, ...extra }
  if (isTuple) result.components = times(1 + below(3), (i) => parameter(i, depth + 1))
  const naming = below(5)
  if (naming > 0) result.name = naming === 1 ? '' : `${pick(['arg', '_v', '$x'])}${index}`
  if (random() < 0.5) result.internalType = isTuple ? `struct Lib.Item${suffix}` : 'enum Lib.Ignored'
  if (naming < 2) seen.add('unnamed')
  if (suffix) seen.add(isTuple ? 'tuple array' : 'type array')
  if (isTuple && depth > 0) seen.add('nested tuple')
  return shuffleKeys(result)
}

function overloads(names, arities, make) {
  return names.flatMap((name) => times(arities, (arity) => shuffleKeys({ name, ...make(arity) })))
}
function mutability(...values) {
  const value = pick(values)
  seen.add(value)
  return value
}
const makeBatch = () =>
  shuffle([
    ...overloads(['transfer', 'swap', 'quote', '_sync', '$fee'], 5, (arity) => ({
      type: 'function',
      inputs: times(arity, (i) => parameter(i)),
      outputs: times(below(4), (i) => parameter(i)),
      stateMutability: mutability('pure', 'view', 'nonpayable', 'payable'),
    })),
    ...overloads(['Moved', 'Filled', 'Paused'], 4, (arity) => ({
      type: 'event',
      inputs: times(arity, (i) => parameter(i, 0, { indexed: random() < 0.5 })),
      ...(random() < 0.5 && { anonymous: false }),
    })),
    ...overloads(['Denied', 'Expired', 'Bad_1'], 3, (arity) => ({
      type: 'error',
      inputs: times(arity, (i) => parameter(i)),
    })),
    {
      type: 'constructor',
      inputs: times(below(4), (i) => parameter(i)),
      stateMutability: mutability('nonpayable', 'payable'),
    },
    { type: 'fallback', stateMutability: mutability('nonpayable', 'payable') },
    { type: 'receive', stateMutability: 'payable' },
  ])

const batches = times(36, makeBatch)
const declarations = batches.flat().length
assert.ok(declarations >= 1500, `only ${declarations} seeded declarations`)
for (const feature of [
  'unnamed',
  'type array',
  'tuple array',
  'nested tuple',
  'pure',
  'view',
  'nonpayable',
  'payable',
])
  assert.ok(seen.has(feature), `generator never produced: ${feature}`)
batches.forEach((abi, i) => accept(`seeded batch ${i}`, abi, { indent: i % 2 ? 2 : undefined }))

// Refusals: each bad item goes first, in the middle and last in an otherwise valid batch.
const arg = (parameter) => fn({ inputs: [parameter] })
const tuple = (component) => p('tuple', 't', { components: [component] })
const badTypes = [
  '',
  'uint7',
  'uint08',
  'uint264',
  'int0',
  'bytes0',
  'bytes33',
  'Uint256',
  'uint256[',
  'uint256]',
  'uint256[-1]',
  'uint256[x]',
  'uint256 []',
  'address[]x',
  'tuples',
  'mapping(address=>uint256)',
]
const badNames = ['1bad', 'has space', 'bad-name', 'a(b', 'a,b', 'né', 'line\nbreak']
const refusals = {
  'anonymous event': [
    event({ anonymous: true }),
    event({ anonymous: true, inputs: [p('bool', 'x', { indexed: true })] }),
  ],
  'non-tuple components': ['uint256', 'address[]'].map((type) =>
    arg(p(type, 'x', { components: [p('bool', 'y')] })),
  ),
  'tuple without components': [
    arg(p('tuple', 'x')),
    arg(p('tuple[2]', 'x')),
    arg(tuple(p('tuple[]', 'x'))),
  ],
  'malformed type': [
    ...badTypes.map((type) => arg(p(type, 'x'))),
    arg(tuple(p('uint7', 'x'))),
    fn({ outputs: [p('bytes33', '')] }),
    arg(p('tuple[', 'x', { components: [p('bool', 'y')] })),
  ],
  'malformed identifier': [
    ...badNames.flatMap((name) => [fn({ name }), arg(p('bool', name))]),
    fn({ name: '' }),
    event({ name: '9E' }),
    { type: 'error', name: 'no good', inputs: [] },
    arg(tuple(p('bool', '1bad'))),
  ],
  'library-only type': [arg(p('Lib.Data storage', 'self')), arg(p('Lib.Kind', 'kind'))],
  'conflicting legacy flags': [
    fn({ constant: false }),
    fn({ payable: true }),
    fn({ constant: true, stateMutability: 'payable' }),
    fn({ constant: false, stateMutability: undefined }),
    fn({ payable: false, stateMutability: undefined }),
    event({ constant: false }),
    event({ payable: false }),
    { type: 'receive', stateMutability: 'payable', payable: true },
    { type: 'constructor', inputs: [], stateMutability: 'payable', payable: false },
    { type: 'fallback', stateMutability: 'nonpayable', payable: true },
  ],
  'unknown kind': ['modifier', 'struct', 'Function', ''].map((type) => fn({ type })),
  'invalid field': [
    fn({ name: 42 }),
    fn({ type: 7 }),
    fn({ inputs: 'none' }),
    fn({ inputs: {} }),
    fn({ outputs: 'bool' }),
    fn({ stateMutability: 'sometimes' }),
    fn({ stateMutability: 1 }),
    arg(null),
    arg(p('bool', 7)),
    arg(p(256, 'x')),
    arg(p('tuple', 'x', { components: 'y' })),
    event({ anonymous: 'no' }),
    event({ inputs: [p('bool', 'x', { indexed: 'yes' })] }),
  ],
}
const valid = samples[0].map(([item]) => item)
let refused = 0
for (const [label, items] of Object.entries(refusals))
  for (const item of items)
    for (const at of [0, valid.length >> 1, valid.length]) {
      refuse(`${label} at ${at}`, JSON.stringify(valid.toSpliced(at, 0, item)))
      refused++
    }
for (const input of ['', '{}', 'null', '[', '[1]', '[] []']) {
  refuse('malformed document', input)
  refused++
}

console.log(
  `ok: ${samples.flat().length} samples, ${declarations} seeded declarations in ${batches.length} batches, ${refused} refusals`,
)
// Count bytes on stdin, including whitespace. Reject a duplicate field,
// unexpected metadata, and nested components before recursion grows unbounded.
const max = 1024 * 1024
let branch = { type: 'bool' }
for (let i = 1; i < 32; i++) branch = tuple(branch)
const full = Array.from({ length: 4096 }, () => ({ type: 'fallback' }))
const acceptedBounds = [
  ['byte limit', '[]'.padEnd(max)],
  ['last parameter depth', JSON.stringify([arg(branch)])],
  ['declaration limit', JSON.stringify(full)],
]
const rejectedBounds = [
  ['byte limit', '[]'.padEnd(max + 1)],
  ['duplicate field', '[{"type":"receive","type":"fallback"}]'],
  ['unexpected field', '[{"type":"fallback","unknown":true}]'],
  ['parameter depth', JSON.stringify([arg(tuple(branch))])],
  ['too many declarations', JSON.stringify([...full, full[0]])],
]
for (const [label, input] of acceptedBounds) acceptJson(label, input)
for (const [label, input] of rejectedBounds) refuse(label, input)
const total = acceptedBounds.length + rejectedBounds.length
console.log(`Bounds: ${total} cases, ${acceptedBounds.length} accepted, ${rejectedBounds.length} refused`)

// Exact contract output from solc 0.5.17, including redundant mutability flags.
accept(
  'solc 0.5.17',
  [
    {
      inputs: [],
      payable: true,
      stateMutability: 'payable',
      type: 'constructor',
    },
    {
      anonymous: false,
      inputs: [
        {
          indexed: true,
          internalType: 'uint256',
          name: 'oldValue',
          type: 'uint256',
        },
        {
          indexed: false,
          internalType: 'uint256',
          name: 'newValue',
          type: 'uint256',
        },
      ],
      name: 'Changed',
      type: 'event',
    },
    {
      payable: true,
      stateMutability: 'payable',
      type: 'fallback',
    },
    {
      constant: false,
      inputs: [],
      name: 'join',
      outputs: [],
      payable: true,
      stateMutability: 'payable',
      type: 'function',
    },
    {
      constant: true,
      inputs: [],
      name: 'ping',
      outputs: [
        {
          internalType: 'bool',
          name: '',
          type: 'bool',
        },
      ],
      payable: false,
      stateMutability: 'pure',
      type: 'function',
    },
    {
      constant: false,
      inputs: [],
      name: 'run',
      outputs: [],
      payable: false,
      stateMutability: 'nonpayable',
      type: 'function',
    },
    {
      constant: true,
      inputs: [],
      name: 'totalSupply',
      outputs: [
        {
          internalType: 'uint256',
          name: '',
          type: 'uint256',
        },
      ],
      payable: false,
      stateMutability: 'view',
      type: 'function',
    },
  ],
  {
    expected: [
      'constructor() payable',
      'event Changed(uint256 indexed oldValue, uint256 newValue)',
      'fallback() external payable',
      'function join() payable',
      'function ping() pure returns (bool)',
      'function run()',
      'function totalSupply() view returns (uint256)',
    ],
  },
)
console.log('solc 0.5.17: 7 declarations')
