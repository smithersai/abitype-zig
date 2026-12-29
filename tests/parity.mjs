import { execFileSync } from 'node:child_process';
import { isDeepStrictEqual } from 'node:util';
import assert from 'node:assert/strict';
import * as current from 'abitype';
import * as legacy from 'legacy';

const cases = [];
const add = (op, value) => cases.push({ op, inputs: Array.isArray(value) ? value : [value] });
const item = value => add('parseAbiItem', value);
const params = value => add('parseAbiParameters', value);
const param = value => add('parseAbiParameter', value);
const abi = (...items) => add('parseAbi', items);
const types = ['address', 'bool', 'string', 'bytes', 'function', 'int', 'uint'];
for (let i = 1; i <= 32; i++) types.push('uint' + 8 * i, 'int' + 8 * i, 'bytes' + i);

for (const type of types) {
  for (const suffix of ['', '[]', '[2]', '[01][]', '[][3][2]']) {
    const t = type + suffix;
    param(t);
    param(t + ' amount');
    param(t + ' indexed amount');
    params('uint, ' + t + ' value, address');
    item('event Sent(' + t + ' indexed who, uint count)');
    item('error Reverted(' + t + ' value)');
    item('function f(' + t + ' x) external view returns (' + t + ' y)');
    item('function f((' + t + ', address who)[] memory data) public payable');
    item('function f(' + t + ' calldata values) pure returns (bytes memory)');
  }
}
for (let i = 0; i <= 264; i++) {
  for (const head of ['uint', 'int', 'bytes']) param(head + i + ' value');
}
for (const mode of ['', ' view', ' pure', ' payable', ' nonpayable']) {
  for (const visibility of ['', ' public', ' external']) {
    item('function value()' + visibility + mode);
    item('function value(uint i)' + visibility + mode + ' returns (bool a, string b)');
  }
}
for (const s of [
  'constructor()', 'constructor(address payable owner) payable', 'receive() external payable',
  'fallback() external', 'fallback() external payable', 'event Empty()', 'error Empty()',
  'function transfer(address to, uint amount) returns (bool)',
  'function set(((uint x,bytes32 y)[] lines, address owner)[] orders) returns ((bool ok,int delta))',
  'function f(uint[] storage items)', 'function f( uint a , bytes b )', 'function f() returns ()',
  'function f(uint a, uint a)', 'event Named(uint indexed, bytes32 hash)', 'function f(uint a, )',
  'function f(bytes32 indexed x)', 'function f(uint memory x)', 'function f(address calldata x)',
  'function f((bool a) memory t)', 'event Foo(uint indexed indexed)', 'function f(())',
  'function f(uint [] a)', 'function f(fixed8x1 x)', 'function f() private', 'function f() view external',
  'function f(uint x);', 'constructor() nonpayable', 'event E() anonymous', 'receive()', 'fallback()',
  'function f(uint', 'event Missing', 'error Bad(uint', 'function foo()', 'invalid', '',
]) item(s);
for (const s of [
  'uint', 'int item', 'uint256[2][] foo', 'bool[0]', 'uint a,', 'address indexed from',
  'string memory', 'address payable user', 'address payable[] accounts', 'address payable',
  'bytes calldata data', 'uint indexed value', '(address a, uint)[] memory values', 'uint $p',
  'uint foo$', 'uint value', 'uint receive', 'bytes memory b', 'uint storage x',
  '(string memory value)', 'uint[] x', 'uint[][] x, bytes32, int8',
  'uint a, (int i, (bytes, string s)[])[] x', 'bytes32[], uint48, bytes',
  'uint256 indexed x', 'int7', 'tuple foo', 'byte', 'uint234[]', 'uint 123', 'uint error',
  'uint bool', 'uint256 calldata x', 'bool private', 'bytes33', 'unknown foo', 'uint[x]', '',
]) params(s);
abi('function f(uint a)', 'function f(address a)', 'event Seen(uint indexed a)', 'error Seen(uint a)');
abi('struct Point { uint x; int y; }', 'function read(Point[] points) returns (Point)');
abi('struct User { address id; }', 'struct Ledger { User[] entries; }', 'event Updated(Ledger ledger)');
abi('struct Empty { bool active; }', 'error Invalid(Empty context)');
abi('struct Bad { Bad self; }', 'function f(Bad x)');
abi('function f(NoSuch value)');

for (const input of ['uint,', 'uint x,', 'uint[ 2]', '(uint x)a', 'uint256[2]x', 'uint  x', 'uint\tx',
  'uint indexed indexed', 'uint256[] calldata', 'uint[2] a', 'uint[]calldata t', 'uint value ', ' uint x',
  'uint  indexed a', 'address  payable', 'uint a junk', 'uint constructor', 'uint receive', 'uint nonpayable']) {
  param(input);
  params(input);
}
for (const s of ['function  f()', 'function f ()', ' function f()', 'function f() ', 'function f()  view',
  'function f(,uint)', 'function f(uint,,bytes)', 'function f()external', 'function f()view', 'function f()returns(bool)',
  'event X(uint a,)', 'function $x()', 'function (uint)', 'function f(uint[0] a)', 'function f(uint )',
  'constructor(uint[] memory x)', 'function foo() returns  (uint)', 'function foo() view returns(uint)',
  'function uint()', 'function bool()', 'event error()', 'function foo()\tview', 'function f(bytes x) returns (bytes calldata)']) item(s);
abi();
abi('struct S { uint x; }');
for (const body of ['uint x', 'uint x;;', 'uint', '', 'bytes memory data;', 'uint x; bool y;']) {
  abi('struct S { ' + body + ' }', 'function f(S s)');
}
abi('struct S { uint x; }', 'struct S { int y; }', 'function f(S s)');
abi('struct S{ uint x; }', 'function f(S s)');
abi('function f(S s)', 'struct S { uint x; }');
abi('struct S { T t; }', 'struct T { S s; }', 'function f(S s)');
for (const n of ['tuple', 'byte', 'after', 'anonymous', 'case', 'let', 'static', 'switch', 'this', 'try',
  'typeof', 'var', 'nonpayable', 'address', 'mapping', 'external', 'indexed', 'public', 'event']) {
  params('uint ' + n);
  item('function ' + n + '()');
}
param('uint a, uint b');
params('uint a @');
item('function f()#');
const actual = JSON.parse(execFileSync(process.argv[2], [], {
  input: JSON.stringify(cases), encoding: 'utf8', maxBuffer: 32 << 20,
}));
assert.equal(actual.length, cases.length);
let totalFailures = 0;
for (const [label, ref] of [['1.2.3', legacy], ['1.3.0', current]]) {
  let failures = 0;
  let rejected = 0;
  for (const [i, { op, inputs }] of cases.entries()) {
    let expected;
    try {
      expected = ref[op](op === 'parseAbi' ? inputs : inputs[0]);
    } catch (err) {
      if (!(err instanceof Error)) throw err;
      expected = null;
      rejected++;
    }
    if (!isDeepStrictEqual(actual[i], expected)) {
      failures++;
      if (failures <= 10) console.error(JSON.stringify({ label, op, inputs, expected, result: actual[i] }).slice(0, 420));
    }
  }
  console.log(label, cases.length, 'cases,', rejected, 'rejections,', failures, 'mismatches');
  totalFailures += failures;
}
assert.equal(totalFailures, 0, 'ABI mismatches');
