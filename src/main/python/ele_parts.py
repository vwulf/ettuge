#!/usr/bin/env python3
"""The site's pages on the parts of Ele, made from Ele's README.

Each part (HTTP, Kubernetes, fibers, ...) has a page docs/FP/ele-<slug>.md and an entry under
Ele in the sidebar. The text is the README's own, so it is written once. `PARTS` says which
sections of the README go on which page.

    python3 src/main/python/ele_parts.py docs/FP     # write the pages (pages.yml does this)
    python3 src/main/python/ele_parts.py --check     # does every name below still exist?

A block is a section (`## ...`, without the module names in brackets), or a piece of one that
opens with a bold title (`**Secrets.** ...`), written "Section > Title". A page that takes a
section leaves out the pieces that another page names, so a new piece shows up by itself.
"""
import os
import re
import sys

README = 'src/main/lean/ele/README.md'
TREE = 'https://github.com/vwulf/ettuge/tree/master/'
BLOB = 'https://github.com/vwulf/ettuge/blob/master/'
MARKER = '<!-- ele-parts -->'

# group: [(slug, sidebar title, one line on what it is, modules, README blocks, rows of the laws table)]
PARTS = {
    'Reaching the outside': [
        ('http', 'HTTP and Streaming', 'Requests and streams over libcurl, with typed errors and a fake server for tests.',
         ['Http', 'HttpStream', 'Curl', 'Lines', 'Sse', 'HttpExplain'],
         ['Streaming HTTP', 'Fault injection > Readable errors'], ['Sse']),
        ('media', 'YouTube and Spotify', 'Two real, paged APIs read as streams.',
         [], ['YouTube and Spotify'], []),
        ('files', 'Files', 'A folder of files as an effect, which a program cannot leave.',
         ['Files'], ['Files, jailed'], ['Files']),
        ('storage', 'Large Files and Caches', 'Files read at any position, a bounded cache, and slow work started early.',
         ['RandomAccess', 'Cache', 'Ahead', 'Metal'], ['Files of records, caches and working ahead'],
         ['RandomAccess', 'Cache', 'Ahead']),
        ('search', 'Search', 'The nearest of many vectors, and keyword search, exact and also from the disk.',
         ['Nearest', 'Vectors', 'OnDisk', 'Rough', 'Keywords', 'KeywordsOnDisk', 'Records'], ['Finding the nearest'],
         ['Nearest', 'Vectors', 'OnDisk', 'Rough', 'Records', 'Keywords']),
        ('batching', 'Batching', 'Many texts written by one model in one bounded memory.',
         ['Batching', 'Blocks', 'Prefix', 'BatchingLaws'], ['Serving many texts from one memory'],
         ['Prefix, Blocks', 'Batching']),
    ],
    'Containers and clusters': [
        ('sandbox', 'Sandbox', 'Code that nobody has checked, run in a container that allows only what the type says.',
         ['Sandbox', 'Perms'], ['Containers'], ['Perms, Sandbox, Sealed']),
        ('docker', 'Docker', 'An Ele program that packs itself into a container, with the rights of its effect row.',
         ['Sealed', 'Dataset', 'Places'],
         ['Containers > Our own programs', 'Containers > Datasets', '=Containers > How strong it is', '=Containers > Limits'],
         ['Perms, Sandbox, Sealed', 'Dataset, Places']),
        ('kubernetes', 'Kubernetes', 'Programs kept running on a cluster, by a loop that is proved never to stop one too many.',
         ['Keep', 'Cluster'], ['On a cluster'], ['Keep, Cluster']),
        ('services', 'Services, Data and Secrets', 'What a program on the cluster may reach, each by its name.',
         ['Service', 'Serve', 'Gate', 'Dataset', 'Secret', 'Places'],
         ['On a cluster > One service', 'On a cluster > Being the service', 'On a cluster > Datasets', 'On a cluster > Secrets', '=On a cluster > Limits'],
         ['Keep, Cluster', 'Dataset, Places']),
    ],
    'Inside a program': [
        ('fibers', 'Fibers and Timeouts', 'Many things at once, and how they are stopped.',
         ['Async', 'Collect', 'Timeout', 'Interrupt'], ['Fibers', 'Interruption and timeouts'],
         ['Async', 'Timeout (examples, by evaluation)', 'Timeout, over whole runs', '`collectAll`, over whole runs']),
        ('channels', 'Channels', 'Typed channels between fibers, with backpressure.',
         ['Chan', 'ChanSched'], ['Channels'], ['Chan']),
        ('errors', 'Typed Errors', 'Failures as part of a program\'s type.',
         ['Abort'], ['Typed errors'], ['Abort', 'Abort (fallbacks)']),
        ('resources', 'Resources and Scopes', 'What is opened is closed, also after a failure.',
         ['Resource', 'Scope'], ['Resources'], ['Resource', 'Scope']),
        ('time', 'Clock, Logs and Retries', 'Time, randomness and logs that a test can control, and retries on a schedule.',
         ['Clock', 'Random', 'Log', 'Retry', 'Live'], ['Time, randomness, logs and retries'], ['Clock', 'Random', 'Retry']),
        ('limits', 'Rate Limits and Budgets', 'How many at once, how many a second, and when to stop.',
         ['Meter', 'Permits'], ['Meters, budgets and breakers'], ['Meter', 'Semaphore, over whole runs']),
        ('config', 'Settings', 'Settings by name, from the environment, a file or a test.',
         ['Config'], ['Settings and layers'], ['Config']),
    ],
    'Running and checking': [
        ('runtime', 'Running for Real', 'The same programs on real threads, and work in processes of its own.',
         ['Runtime', 'Workers'], ['Running for real', 'Worker processes'], []),
        ('traces', 'Traces', 'What ties a real run to the model that the proofs are about.',
         ['Trace', 'TraceLaws', 'TraceSched', 'Linearize', 'Progress'], ['Traces: tying real runs to the model'],
         ['Trace', 'Scheduler, over whole runs']),
        ('tests', 'Faults and Random Tests', 'Failures on purpose, and random programs run against the model.',
         ['Faults'], ['Fault injection', 'Property tests and soaks'], ['Faults']),
    ],
}
ALL = [p for ps in PARTS.values() for p in ps]
# Sections of the README that are not about one part: on the Ele page, or with a page of their own.
ELSEWHERE = ['Design rules', 'Encoding notes', 'The TTS tool', 'AI, tools and MCP', 'ele-λ: λ-RLM',
             'Laws proved so far', 'Roadmap', 'Acknowledgements and licenses']


def sidebar():
    """Entries for ESSAY_THREADS in pages.yml."""
    return [(f'docs/FP/ele-{slug}.md', title, n) for n, (slug, title, *_) in enumerate(ALL, 1)]


def blocks(text):
    """[(section, piece or '', level of its title, lines)], in the README's order."""
    out, fence, sec, sub = [], False, '', ''
    for line in text.split('\n'):
        if line.startswith('```'):
            fence = not fence
        h = None if fence else re.match(r'(##+) (.+)', line)
        # Only a whole title in bold opens a piece: `**Secrets.** ...`, not `**Proved**, for ...`
        b = None if fence or not out or (out[-1][3] and out[-1][3][-1].strip()) else re.match(r'\*\*([^*]+)\.\*\* ?(.*)', line)
        if h:
            name = re.sub(r' \((`.*)\)$', '', h[2])
            sec, sub = (name, '') if h[1] == '##' else (sec, name)
            out.append((sec, sub, len(h[1]), []))
        elif b:
            out.append((sec, b[1], 3, [b[2]]))
        elif out:
            out[-1][3].append(line)
    return out


def laws(text):
    rows = {}
    for sec, _, _, lines in blocks(text):
        if sec == 'Laws proved so far':
            for l in lines:
                m = re.match(r'\| (.+?) \| (.+) \|$', l)
                if m and m[1] != 'Module':
                    rows[m[1]] = m[2]
    return rows


def links(body):
    """Make the README's links work on the site."""
    def rel(m):
        path, _, frag = m[1].partition('#')
        path = os.path.normpath(os.path.join(os.path.dirname(README), path))
        return f'](https://github.com/vwulf/ettuge/{"blob" if path.endswith(".md") else "tree"}/master/{path}' + (f'#{frag})' if frag else ')')
    body = re.sub(r'\]\((\.[^)]*)\)', rel, body)
    home = {'Interruption': 'fibers', 'Interruption and timeouts': 'fibers', 'Fibers': 'fibers', 'Traces': 'traces'}
    return re.sub(r'\(see ([A-Z][\w ]+)\)',
                  lambda m: f'(see [{m[1]}](ele-{home[m[1]]}))' if m[1] in home else m[0], body)


def chosen(all_blocks, wanted):
    """The blocks of one page. `=` means that another page has the block too."""
    named = {w for p in ALL for w in p[4] if ' > ' in w and not w.startswith('=')}
    got = []
    for w in wanted:
        sec, _, sub = w.lstrip('=').partition(' > ')
        got.append([b for b in all_blocks if b[0] == sec and (b[1] == sub if sub else f'{sec} > {b[1]}' not in named)])
    return got


def page(part, all_blocks, rows):
    slug, title, line, modules, wanted, law = part
    out = [f'# Ele: {title}', '{: .no_toc }', '', f'> {line} A part of [Ele](ele-effects), whose [paper](ele-paper.pdf) (PDF, draft) '
           'has the whole design and its proofs.'
           + (' The code is in ' + ', '.join(f'[`{m}.lean`]({BLOB}src/main/lean/ele/Ele/{m}.lean)' for m in modules) + '.' if modules else
              f' The code is in [`EleMedia`]({TREE}src/main/lean/ele/EleMedia).')
           + f' This text is from [Ele\'s README]({BLOB}{README}).', '']
    groups = chosen(all_blocks, wanted)
    sections = len([g for g, w in zip(groups, wanted) if ' > ' not in w])
    body, heads = [], 0
    for g in groups:
        for sec, sub, level, lines in g:
            name = sub or sec
            # One section on the page: the page's title stands for its title, and the rest moves up.
            shift = 1 if sections < 2 else 0
            if sub or sections > 1:
                body += ['#' * max(2, level - shift) + ' ' + name, '']
                heads += 1
            t = '\n'.join(lines).strip()
            if not t:
                continue
            body += [t[0].upper() + t[1:], '']
    if law:
        body += ['## Laws', '', f'The names are those of the theorems in [`src/main/lean/ele`]({TREE}src/main/lean/ele).', '',
                 '| Module | Law |', '|---|---|'] + [f'| {r} | {rows[r]} |' for r in law] + ['']
        heads += 1
    group, near = next((g, [p for p in ps if p[0] != slug]) for g, ps in PARTS.items() if slug in [p[0] for p in ps])
    body += ['---', '', f'{group}, also: ' + ', '.join(f'[{p[1]}](ele-{p[0]})' for p in near) + '. [All parts](ele-effects#parts).', '']
    if heads > 2:
        out += ['## On this page', '{: .no_toc }', '', '* TOC', '{:toc}', '']
    return '\n'.join(out) + '\n' + links('\n'.join(body))


def index():
    out = []
    for group, parts in PARTS.items():
        out += [f'### {group}', ''] + [f'- [{t}](ele-{s}): {l[0].lower() + l[1:]}' for s, t, l, *_ in parts] + ['']
    return '\n'.join(out).rstrip()


def problems(text):
    bs, rows, bad = blocks(text), laws(text), []
    for slug, _, _, modules, wanted, law in ALL:
        for w, g in zip(wanted, chosen(bs, wanted)):
            if not g:
                bad.append(f'ele-{slug}: the README has no "{w.lstrip("=")}"')
        bad += [f'ele-{slug}: no row "{r}" in the table of laws' for r in law if r not in rows]
        bad += [f'ele-{slug}: no module {m}' for m in modules
                if not os.path.exists(f'{os.path.dirname(README)}/Ele/{m}.lean')]
    used = {w.lstrip('=').split(' > ')[0] for p in ALL for w in p[4]} | set(ELSEWHERE)
    bad += [f'the README\'s section "{s}" is on no page' for s in dict.fromkeys(b[0] for b in bs) if s not in used]
    return bad


def main():
    text = open(README, encoding='utf-8').read()
    bad = problems(text)
    if sys.argv[1:] == ['--check']:
        print('\n'.join(bad) or f'{len(ALL)} parts, all found')
        sys.exit(bool(bad))
    for b in bad:            # never a reason not to publish the site
        print(f'::warning::ele_parts.py: {b}')
    out, bs = sys.argv[1], blocks(text)
    rows = laws(text)
    for part in ALL:
        part = (*part[:5], [r for r in part[5] if r in rows])
        with open(f'{out}/ele-{part[0]}.md', 'w', encoding='utf-8') as f:
            f.write(page(part, bs, rows))
    hub = f'{out}/ele-effects.md'
    s = open(hub, encoding='utf-8').read()
    with open(hub, 'w', encoding='utf-8') as f:
        f.write(s.replace(MARKER, index()))


if __name__ == '__main__':
    main()
