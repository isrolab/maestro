#!/usr/bin/env python3
"""Builds a fake home for documentation screenshots: a made-up "acme-shop" project, 30 days of Claude Code
transcripts, plan usage history, a fake account, and a stand-in `claude` command (fake-claude.sh) that plays
scripted sessions and sends real hook events. Nothing here touches your own ~/.claude or account.

Usage: scripts/demo/make-demo.py <fake-home>      then scripts/demo/run-demo.sh <fake-home> [maestro options]
All names, numbers and code are invented.
"""
import json, os, random, shutil, subprocess, sys, uuid
from datetime import datetime, timedelta, timezone

if len(sys.argv) != 2:
    sys.exit('usage: scripts/demo/make-demo.py <fake-home>   (a new or empty folder, or one made by this script)')
HOME = os.path.realpath(os.path.abspath(os.path.expanduser(sys.argv[1])))
MARKER = '.maestro-demo'      # written in every demo home: only such a folder is ever deleted and rebuilt
HERE = os.path.dirname(os.path.abspath(__file__))
random.seed(7)


def jdump(o):   # compact, as Claude Code writes it (Maestro matches '"type":"assistant"' byte for byte)
    return json.dumps(o, separators=(',', ':'))

now = datetime.now(timezone.utc)
local = datetime.now().astimezone()

def iso(t): return t.astimezone(timezone.utc).strftime('%Y-%m-%dT%H:%M:%S.%f')[:-3] + 'Z'
def write(path, text, mode=0o644):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'w') as f: f.write(text)
    os.chmod(path, mode)

def refuse(why): sys.exit(f'make-demo.py: refusing to use {HOME}: {why}')
real_home = os.path.realpath(os.path.expanduser('~'))
if HOME == '/' or HOME == real_home:
    refuse('it is / or your home folder')
if real_home.startswith(HOME.rstrip('/') + '/'):
    refuse('it contains your home folder')
if os.path.exists(HOME):
    if not os.path.isdir(HOME) or os.path.islink(HOME):
        refuse('it is not a folder')
    if os.listdir(HOME) and not os.path.exists(os.path.join(HOME, MARKER)):
        refuse(f'it is not empty and has no {MARKER} marker (it was not made by this script)')
    shutil.rmtree(HOME)
os.makedirs(HOME)
write(os.path.join(HOME, MARKER), 'Demo home made by scripts/demo/make-demo.py; safe to delete.\n')
CODE = os.path.join(HOME, 'Code')
PROJECTS = {name: os.path.join(CODE, name) for name in ['acme-shop', 'acme-api', 'design-system', 'docs-site']}

# --- Shell, fake claude, account -----------------------------------------------------------------------
write(f'{HOME}/.zshenv', f'export PATH="{HOME}/bin:$PATH"\nexport PROMPT="%~ %# "\n')
write(f'{HOME}/.zshrc', f'export PATH="{HOME}/bin:$PATH"\nPROMPT="%~ %# "\n')
os.makedirs(f'{HOME}/bin', exist_ok=True)
shutil.copy(os.path.join(HERE, 'fake-claude.sh'), f'{HOME}/bin/claude')
os.chmod(f'{HOME}/bin/claude', 0o755)
write(f'{HOME}/.claude.json', json.dumps({'oauthAccount': {
    'displayName': 'Sam Rivera', 'fullName': 'Sam Rivera', 'emailAddress': 'sam@example.com',
    'organizationName': 'Acme Studio', 'organizationRole': 'admin', 'planDisplayName': 'Max',
    'billingType': 'stripe_subscription', 'hasExtraUsageEnabled': False,
    'accountCreatedAt': '2025-03-14T09:00:00Z', 'subscriptionCreatedAt': '2026-02-02T10:30:00Z'}}, indent=1))
write(f'{HOME}/.claude/settings.json', '{}\n')

# --- The acme-shop repository ----------------------------------------------------------------------------
shop = PROJECTS['acme-shop']
files = {
    'package.json': '{\n  "name": "acme-shop",\n  "private": true,\n  "scripts": { "dev": "vite", "test": "vitest" }\n}\n',
    'README.md': '# Acme Shop\n\nOnline shop for Acme Studio: catalogue, cart and checkout.\n',
    'src/main.tsx': 'import { App } from "./App"\n\ncreateRoot(document.getElementById("root")!).render(<App />)\n',
    'src/App.tsx': 'export function App() {\n  return <Shop />\n}\n',
    'src/cart/total.ts': 'export function cartTotal(items: Item[]): number {\n  return items.reduce((s, i) => s + i.price * i.qty, 0)\n}\n',
    'src/cart/Cart.tsx': 'export function Cart({ items }: Props) {\n  return <ul>{items.map(i => <CartLine key={i.id} item={i} />)}</ul>\n}\n',
    'src/checkout/CheckoutForm.tsx': 'export function CheckoutForm() {\n  return <form>{/* address, payment */}</form>\n}\n',
    'src/checkout/payment.ts': 'export async function pay(amount: number) {\n  return api.post("/payments", { amount })\n}\n',
    'src/catalog/ProductList.tsx': 'export function ProductList({ products }: Props) {\n  return <Grid>{products.map(p => <ProductCard key={p.id} product={p} />)}</Grid>\n}\n',
    'src/catalog/search.ts': 'export function search(products: Product[], q: string) {\n  return products.filter(p => p.name.toLowerCase().includes(q.toLowerCase()))\n}\n',
    'tests/cart.test.ts': 'test("total", () => {\n  expect(cartTotal([{ price: 10, qty: 2 }])).toBe(20)\n})\n',
}
for rel, text in files.items(): write(os.path.join(shop, rel), text)
def git(*args, env=None, cwd=shop):
    e = dict(os.environ, GIT_AUTHOR_NAME='Sam Rivera', GIT_AUTHOR_EMAIL='sam@example.com',
             GIT_COMMITTER_NAME='Sam Rivera', GIT_COMMITTER_EMAIL='sam@example.com', **(env or {}))
    subprocess.run(['git', *args], cwd=cwd, env=e, check=True, capture_output=True)
git('init', '-q', '-b', 'main')
history = [
    ('Set up the shop with Vite and React', None),
    ('Product list and search', 'src/catalog/search.ts'),
    ('Cart with quantities', 'src/cart/Cart.tsx'),
    ('Cart total with taxes', 'src/cart/total.ts'),
    ('Checkout form: address and payment', 'src/checkout/CheckoutForm.tsx'),
    ('Pay through the payments API', 'src/checkout/payment.ts'),
    ('Tests for the cart total', 'tests/cart.test.ts'),
]
for n, (msg, touch) in enumerate(history):
    when = (now - timedelta(days=9 - n, hours=random.randint(1, 6))).strftime('%Y-%m-%dT%H:%M:%S')
    if touch:
        with open(os.path.join(shop, touch), 'a') as f: f.write(f'// {msg.lower()}\n')
    git('add', '-A'); git('commit', '-q', '-m', msg, env={'GIT_AUTHOR_DATE': when, 'GIT_COMMITTER_DATE': when})
git('checkout', '-q', '-b', 'feature/discount-codes')
with open(os.path.join(shop, 'src/checkout/payment.ts'), 'a') as f: f.write('export const currency = "EUR"\n')
when = (now - timedelta(hours=20)).strftime('%Y-%m-%dT%H:%M:%S')
git('commit', '-q', '-am', 'Pay in euros', env={'GIT_AUTHOR_DATE': when, 'GIT_COMMITTER_DATE': when})
# Work in progress: one staged change, the rest is done by the fake instances while the demo runs.
with open(os.path.join(shop, 'README.md'), 'a') as f: f.write('\n## Discount codes\n\nCodes are checked at checkout.\n')
git('add', 'README.md')
for name, path in PROJECTS.items():
    if name != 'acme-shop': write(os.path.join(path, 'README.md'), f'# {name}\n')

# --- 30 days of transcripts --------------------------------------------------------------------------------
def enc(path): return path.replace('/', '-').replace('.', '-')
titles = {
    'acme-shop': ['Add discount codes to checkout', 'Fix cart total rounding', 'Product search by tag',
                  'Refactor the cart total', 'Speed up the product list', 'Checkout error messages'],
    'acme-api': ['Orders endpoint pagination', 'Rate-limit the login route', 'Payments webhook retries'],
    'design-system': ['Button variants', 'Dark mode colours'],
    'docs-site': ['Getting started guide'],
}
weights = {'acme-shop': 6, 'acme-api': 3, 'design-system': 2, 'docs-site': 1}
models = [('claude-opus-5-6', 8), ('claude-sonnet-5-6', 3), ('claude-haiku-5-5', 1)]
edit_files = {'acme-shop': list(files)[3:], 'acme-api': ['src/orders.ts', 'src/auth.ts', 'src/payments.ts'],
              'design-system': ['src/Button.tsx', 'src/theme.ts'], 'docs-site': ['docs/start.md']}

def pick(pairs):
    total = sum(w for _, w in pairs); r = random.uniform(0, total)
    for v, w in pairs:
        r -= w
        if r <= 0: return v
    return pairs[-1][0]

start_day = (local - timedelta(days=29)).replace(hour=0, minute=0, second=0, microsecond=0)
for d in range(30):
    day = start_day + timedelta(days=d)
    busy = 0.35 + 0.65 * (d / 29)                      # busier lately
    if day.weekday() >= 5: busy *= 0.4
    for s in range(max(1, int(random.gauss(5 * busy, 1.2)))):
        project = pick(list(weights.items()))
        cwd = PROJECTS[project]
        sid = str(uuid.uuid4())
        t = day + timedelta(hours=random.uniform(8, 19), minutes=random.uniform(0, 59))
        if t > local - timedelta(minutes=20): continue
        lines = [jdump({'type': 'ai-title', 'sessionId': sid, 'aiTitle': random.choice(titles[project])})]
        model = pick(models)
        for turn in range(random.randint(2, 7)):
            turn_start = t
            for call in range(random.randint(4, 16)):
                t += timedelta(seconds=random.uniform(4, 40))
                content = [{'type': 'text', 'text': 'Working on it.'}]
                if random.random() < 0.3:
                    content.append({'type': 'tool_use', 'id': 'toolu_' + uuid.uuid4().hex[:20], 'name': random.choice(['Edit', 'Write', 'Edit']),
                                    'input': {'file_path': os.path.join(cwd, random.choice(edit_files[project]))}})
                elif random.random() < 0.4:
                    content.append({'type': 'tool_use', 'id': 'toolu_' + uuid.uuid4().hex[:20], 'name': random.choice(['Read', 'Bash', 'Grep']), 'input': {}})
                scale = 1.6 if model == 'claude-opus-5-6' else 1
                lines.append(jdump({
                    'type': 'assistant', 'sessionId': sid, 'cwd': cwd, 'timestamp': iso(t), 'uuid': str(uuid.uuid4()),
                    'message': {'id': 'msg_' + uuid.uuid4().hex[:24], 'model': model, 'content': content,
                                'usage': {'input_tokens': random.randint(2, 60), 'output_tokens': int(random.randint(80, 1400) * scale),
                                          'cache_read_input_tokens': int(random.randint(40000, 140000) * scale),
                                          'cache_creation_input_tokens': random.randint(500, 9000)}}}))
            lines.append(jdump({'type': 'system', 'subtype': 'turn_duration', 'sessionId': sid, 'cwd': cwd,
                                     'timestamp': iso(t), 'uuid': str(uuid.uuid4()),
                                     'durationMs': int((t - turn_start).total_seconds() * 1000)}))
            if random.random() < 0.06:
                lines.append(jdump({'type': 'system', 'subtype': 'compact_boundary', 'sessionId': sid, 'cwd': cwd,
                                         'timestamp': iso(t), 'uuid': str(uuid.uuid4()),
                                         'compactMetadata': {'trigger': 'auto', 'preTokens': 160000}}))
            t += timedelta(minutes=random.uniform(1, 9))   # you read and answer
        write(f'{HOME}/.claude/projects/{enc(cwd)}/{sid}.jsonl', '\n'.join(lines) + '\n')

# --- Plan usage: Max plan, a weekly window that resets in about 45 hours ----------------------------------------
# Relative to now, so the pictures always show a week well under way (a fixed weekday could fall just after the
# reset and show an empty week).
reset = (local + timedelta(hours=45)).replace(minute=0, second=0, microsecond=0)
week_start = reset - timedelta(days=7)
REF = datetime(2001, 1, 1, tzinfo=timezone.utc).timestamp()
samples, pct, t = [], 0.0, week_start + timedelta(hours=2)
while t < local - timedelta(minutes=30):
    if 8 <= t.hour <= 19 and t.weekday() < 5: pct += random.uniform(0.3, 0.8)
    samples.append({'time': t.timestamp() - REF, 'weekPercent': round(min(pct, 46)), 'weekResetsAt': reset.timestamp() - REF})
    t += timedelta(minutes=40)
support = f'{HOME}/Library/Application Support/Maestro'
write(f'{support}/plan-history.json', jdump(samples))
write(f'{HOME}/.demo-plan.json', jdump({'week_percent': min(round(pct), 46), 'week_reset': int(reset.timestamp()),
                                               'five_hour_percent': 38, 'five_hour_reset': int((local + timedelta(hours=2, minutes=12)).timestamp())}))
os.makedirs(f'{HOME}/Library/Mobile Documents/com~apple~CloudDocs', exist_ok=True)   # for the iPhone/iPad export
print('Demo home ready:', HOME)
print('Projects:', ', '.join(PROJECTS))
