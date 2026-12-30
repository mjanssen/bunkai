"""Makes the sample data: git projects in `<work>/home/code` and GitHub's answers in `<work>/github`.
python3 sample.py <repository> <work>

People, issues, pull requests and all projects but Bunkai are made up. All times count back from now."""
import hashlib, io, json, os, struct, subprocess, sys, tarfile, time, zlib

REPO, WORK = sys.argv[1:3]
HOME, CODE = WORK + '/home', WORK + '/home/code'
NOW, HOUR, DAY = int(time.time()), 3600, 86400
# The sample pull request adds this commit's own force-push code. Fixed, so that later changes to
# that code do not break this script.
SOURCE = '53ed855581ab5deca0662b296f5ab67dc06fcc12'
ENV = dict(PATH='/usr/bin:/bin:/opt/homebrew/bin', HOME=HOME, GIT_CONFIG_NOSYSTEM='1', GIT_AUTHOR_NAME='demo',
           GIT_AUTHOR_EMAIL='demo@example.com', GIT_COMMITTER_NAME='demo', GIT_COMMITTER_EMAIL='demo@example.com')


def git(folder, *args, at=None):
    env = dict(ENV, GIT_AUTHOR_DATE=f'{int(at)} +0000', GIT_COMMITTER_DATE=f'{int(at)} +0000') if at else ENV
    done = subprocess.run(['git', *args], cwd=folder, env=env, capture_output=True, text=True)
    if done.returncode:
        sys.exit(f'git {" ".join(args)}: {done.stderr}')
    return done.stdout


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'w') as f:
        f.write(text)


def commit(folder, title, at, files):
    for name, text in files.items():
        if text is None:
            os.remove(f'{folder}/{name}')
        else:
            write(f'{folder}/{name}', text)
    git(folder, 'add', '-A')
    git(folder, 'commit', '-qm', title, at=at)


def pushed(folder, branch):
    """Makes it look like the branch was pushed: nothing here has a real remote."""
    git(folder, 'update-ref', f'refs/remotes/origin/{branch}', branch)


def project(name, days, titles, files):
    """A project with a commit for each title, over so many days; `files` has those of some commits."""
    folder = f'{CODE}/{name}'
    os.makedirs(folder)
    git(folder, 'init', '-qb', 'main')
    git(folder, 'remote', 'add', 'origin', f'git@github.com:mjanssen/{name}.git')
    for k, title in enumerate(titles):
        commit(folder, title, NOW - days * DAY + k * (days * DAY - 2 * HOUR) / len(titles), files.get(k, {f'docs/log/{k}.md': title}))
    pushed(folder, 'main')
    git(folder, 'symbolic-ref', 'refs/remotes/origin/HEAD', 'refs/remotes/origin/main')
    return folder


def worktree(root, branch, behind, days, commits, dirty=()):
    """A worktree that starts `behind` commits before main and got its last commit `days` ago."""
    folder = f'{root}-{branch.replace("/", "-")}'
    git(root, 'worktree', 'add', '-q', '--no-track', '-b', branch, folder, f'main~{behind}')
    for k, (title, files) in enumerate(commits):
        commit(folder, title, NOW - days * DAY - (len(commits) - 1 - k) * 5 * HOUR - HOUR / 2, files)
    pushed(root, branch)
    for name in dirty:
        with open(f'{folder}/{name}', 'a') as f:
            f.write('// next\n')
    return folder


# ---- Bunkai itself. Main has everything but force-push, which is what the pull request adds.
archive = subprocess.run(['git', '-C', REPO, 'archive', SOURCE, 'app', 'make-app.sh', 'workspace.blood'], capture_output=True)
if archive.returncode:
    sys.exit(f'sample.py needs commit {SOURCE[:7]} of this repository: {archive.stderr.decode()}')
with tarfile.open(fileobj=io.BytesIO(archive.stdout)) as tar:
    after = {m.name: tar.extractfile(m).read().decode() for m in tar if m.isfile()}
main = dict(after)
GIT, STATE, VIEW, TESTS, SETTINGS = 'app/git.blood', 'app/state.blood', 'app/view.blood', 'app/bunkai_tests.blood', 'app/settings.blood'


def cut(name, start, end, new=''):
    """Takes out what is from `start` up to `end`."""
    a = main[name].index(start)
    main[name] = main[name][:a] + new + main[name][main[name].index(end, a):]


cut(GIT, '    /// Commits on the pushed copy', '    /// Why the worktree looks')
cut(GIT, '        // Fails when the branch was never pushed', '    }\n    let outs')
cut(GIT, '            trees[i].remote_only = ', '        }\n        let gone', '            at += 5\n')
cut(GIT, '/// Replaces the pushed copy', '/// Pushes the branch and opens')
cut(GIT, '    } else if a[0] == "push"', '    } else if a[0] == "pr"')
cut(GIT, '        if a[0] == "rebase" && message', '        let made =')
cut(STATE, '    } else if job == "push"', '    } else if job == "fetch"')
cut(STATE, "    if ch == 'P' {", "    if ch == 'r' {")
cut(VIEW, '        if t.remote_only > 0 { prop(', '        prop(mut v, "subject"')
cut(VIEW, '            if s.selected() is .Some(t) && t.remote_only > 0', '            if s.made > 0',
    '            action(mut v, "rebase", "arrow.triangle.branch", "Rebase onto main", "r", .Act { ch: \'r\' })\n')
main[TESTS] = main[TESTS][:main[TESTS].index('test "P asks before')].rstrip() + '\n'

# The pull request also changes files elsewhere: a deep folder, the same name twice, one new and one deleted.
CHECKS, GUIDES = '.github/workflows/check.yml', 'docs/guides/worktrees'
main[CHECKS] = 'name: check\non: pull_request\njobs:\n  check:\n    runs-on: macos-15\n    steps:\n      - uses: actions/checkout@v5\n      - run: blood check\n'
main[f'{GUIDES}/README.md'] = '# Worktrees\n\n- [Add one](add.md)\n- [Rebase one](rebase.md)\n'
main[f'{GUIDES}/push-by-hand.md'] = '# Push a rebased branch\n\nBunkai cannot do this yet. Run `git push --force-with-lease` in the worktree.\n'
elsewhere = {
    CHECKS: main[CHECKS] + '      - run: blood test\n',
    f'{GUIDES}/README.md': main[f'{GUIDES}/README.md'] + '- [Push one after a rebase](after-a-rebase/README.md)\n',
    f'{GUIDES}/push-by-hand.md': None,
    f'{GUIDES}/after-a-rebase/README.md': '# Push after a rebase\n\nPress `P` to replace the pushed copy of the branch.\n\nBunkai refuses when someone else pushed to it since.\n'}

# Two lines that differ in an old commit, in main and in a branch make that branch conflict.
LINES = {SETTINGS: '/// Changes the config; false when that fails.', STATE: '/// What the bottom bar says while a job runs.'}
reworded = lambda text: {f: main[f].replace(line, text) for f, line in LINES.items()}
titles = ['Scan every worktree in one batch', 'Predict rebase conflicts with merge-tree', 'Show issues beside the worktrees',
          'Keep a copy of issues on disk', 'Read pull requests', 'Show the changes of a pull request', 'Read code with vim keys',
          'Put local changes back after a rebase', 'Color code in the background', 'Jump to where a name is defined',
          'Settings for the terminal and folders', 'Keep review comments until they are submitted', 'Show avatars',
          'Check out a pull request as a worktree', 'Find projects from the sidebar', 'Mark worktrees that look abandoned',
          'Remove several worktrees at once', 'Resolve discussions in place', 'Open a new pull request right away']
bunkai = project('bunkai', 30, titles, {0: {**main, **reworded('/// To do.')}, 13: main})
force_push = worktree(bunkai, 'feat/force-push', 0, 0, [
    ('Push a rebased branch with a lease', {GIT: after[GIT]}),
    ('Ask before replacing commits on origin', {STATE: after[STATE], VIEW: after[VIEW], **elsewhere}),
    ("Test that someone else's commits survive", {TESTS: after[TESTS]})])
worktree(bunkai, 'feat/review-drafts', 4, 1, [
    ('Store review comments per pull request', {'docs/a.md': 'a'}), ('Submit all comments with one verdict', {'docs/b.md': 'b'}),
    ('Show unsent comments beside the code', {'docs/c.md': 'c'})], ['app/review.blood', 'app/review_tests.blood', 'app/diff/view.blood'])
worktree(bunkai, 'fix/hotkey-after-hide', 2, 0, [('Wait for the last frames before hiding', {'docs/d.md': 'd'})])
worktree(bunkai, 'refactor/settings-file', 9, 6, [
    ('Move the config to its own type', reworded('/// Everything in one value.')), ('Read old config files too', {'docs/e.md': 'e'})])
worktree(bunkai, 'spike/fuzzy-search', 14, 41, [('Try fuzzy matching for branch names', {'docs/f.md': 'f'})])

# ---- The other projects.
cart = 'export const total = (lines) => lines.reduce((sum, l) => sum + {}, 0)\n'
shop = project('storefront', 50, [
    'Start the storefront', 'Add the cart', 'Keep the cart between visits', 'Load product images lazily', 'Add address lookup',
    'Show stock per size', 'Move to server components', 'Cache product pages', 'Add Apple Pay', 'Fix focus in the size picker',
    'Translate the checkout', 'Round totals per line'],
    {0: {'cart.ts': cart.format('l.price * l.qty')}, 11: {'cart.ts': cart.format('round(l.price * l.qty)')}})
worktree(shop, 'feat/gift-cards', 4, 2, [('Add gift cards to the cart', {'gift.ts': '//\n'}), ('Redeem part of a gift card', {'gift.test.ts': '//\n'})], ['cart.ts'])
worktree(shop, 'fix/rounding-in-totals', 6, 3, [('Count in cents', {'cart.ts': cart.format('cents(l.price) * l.qty')})])
worktree(shop, 'chore/node-24', 8, 36, [('Run CI on Node 24', {'.nvmrc': '24\n'})])
api = project('payments-api', 60, [
    'Start the service', 'Add idempotency keys', 'Retry webhooks', 'Store refunds', 'Sign webhook bodies', 'Split read and write pools',
    'Add refund reasons', 'Log slow queries'], {0: {'main.rs': 'fn main() {}\n'}})
worktree(api, 'feat/partial-refunds', 1, 1, [
    ('Allow refunds per line', {'refund.rs': '\n'}), ('Check the amount left', {'left.rs': '\n'}), ('Add the refund endpoint', {'http.rs': '\n'}),
    ('Document partial refunds', {'refunds.md': '\n'})])
worktree(api, 'fix/webhook-retries', 0, 0, [('Back off between webhook retries', {'retry.rs': '//\n'})], ['retry.rs', 'main.rs'])
infra = project('infra', 80, ['Start', 'Add staging', 'Rotate keys every month', 'Move logs to object storage'], {})
worktree(infra, 'feat/preview-environments', 2, 4, [('Give every pull request its own address', {'preview.tf': '\n'})])
project('dotfiles', 120, ['Start', 'Add git aliases', 'New prompt'], {})
# Bunkai puts the project with the latest activity first, and git keeps that in these files.
for k, name in enumerate(['bunkai', 'storefront', 'payments-api', 'infra', 'dotfiles']):
    for folder, _, names in os.walk(f'{CODE}/{name}/.git'):
        for f in names:
            if f == 'index' or (f == 'HEAD' and folder.endswith('logs')):
                os.utime(f'{folder}/{f}', (NOW - (k + 1) * HOUR,) * 2)
write(HOME + '/.config/bunkai/config', 'root ~/code\nterminal Terminal\n')

# ---- GitHub, in the shapes of `Index`, `Page` and `Talk` in app/issue/issues.blood.
# Nobody on GitHub had these names on 2026-12-29, apart from mjanssen.
ME, NOOR, TOM, PRIYA, ELIAS = 'mjanssen', 'noorvdmeer-dev', 'tkowalski-codes', 'priya-nair-codes', 'elias-bergstrom-io'
FACES = {ME: (124, 92, 214), NOOR: (214, 110, 92), TOM: (76, 154, 120), PRIYA: (206, 146, 58), ELIAS: (82, 132, 204)}
LABELS = {'bug': 'd73a4a', 'enhancement': 'a2eeef', 'performance': 'fbca04', 'git': 'f9826c', 'github': '8957e5', 'keyboard': '1d76db',
          'docs': '0075ca', 'good first issue': '7057ff', 'settings': 'bfd4f2'}
CACHE = HOME + '/Library/Caches/bunkai'


def avatar(login, color):
    """A square of blocks like GitHub's own, as a PNG."""
    bits = hashlib.md5(login.encode()).digest()
    block = lambda x, y: 0 <= x < 5 and 0 <= y < 5 and bits[(min(x, 4 - x) * 5 + y) % 16] & 1
    rows = b''.join(b'\0' + b''.join(bytes(color if block((x - 35) // 70, (y - 35) // 70) else (240,) * 3) for x in range(420)) for y in range(420))
    chunk = lambda kind, data: struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data))
    os.makedirs(CACHE + '/faces', exist_ok=True)
    with open(f'{CACHE}/faces/{login}', 'wb') as f:
        f.write(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', 420, 420, 8, 2, 0, 0, 0)) + chunk(b'IDAT', zlib.compress(rows)) + chunk(b'IEND', b''))


for login, color in FACES.items():
    avatar(login, color)
face = lambda login: f'https://example.com/{login}'


def issue(n, title, author, opened, updated, comments, labels, people=(), closed=False, **pull):
    """`opened` in days and `updated` in hours ago."""
    return dict(n=n, title=title, author=author, face=face(author), closed=closed, created=int(NOW - opened * DAY), updated=int(NOW - updated * HOUR),
                comments=comments, labels=[dict(name=l, color=LABELS[l]) for l in labels], people=list(people), pull=pull, gen=1)


def pull(*args, head, review='', checks='SUCCESS', asked=(), **more):
    names = {k: more.pop(k) for k in ('draft', 'merged', 'fork') if k in more}
    return issue(*args, **more, head=head, base='main', review=review, checks=checks, asked=list(asked), **names)


issues = [
    issue(61, 'Rebase every easy worktree of a project at once', NOOR, 2, 0.7, 4, ['enhancement', 'git'], [ME]),
    issue(58, 'Window opens a second late right after a scan', TOM, 3, 2, 6, ['bug', 'performance'], [ME]),
    issue(60, 'Search issues by label and author', PRIYA, 2.5, 6, 2, ['enhancement', 'github']),
    issue(57, 'Conflicts are not predicted for submodules', ELIAS, 5, 22, 3, ['bug', 'git']),
    issue(55, 'Choose another hotkey in the settings', PRIYA, 8, 29, 9, ['enhancement', 'settings', 'keyboard'], [NOOR]),
    issue(52, 'Show which worktrees have a running dev server', ME, 11, 48, 1, ['enhancement']),
    issue(49, 'Copy the GitHub address of a selected line', TOM, 13, 72, 2, ['enhancement', 'keyboard']),
    issue(47, 'Explain what makes a worktree stale', ELIAS, 16, 96, 0, ['docs', 'good first issue']),
    issue(44, 'Pull requests from forks show no avatar', NOOR, 18, 120, 3, ['bug', 'github'], [TOM]),
    issue(38, 'Support GitLab merge requests', PRIYA, 30, 216, 12, ['enhancement']),
    issue(31, 'Remember the last project between starts', ME, 36, 288, 2, ['enhancement', 'settings']),
    issue(56, 'Branch names with an emoji cut off the row', TOM, 7, 24, 2, ['bug'], closed=True),
    issue(51, 'Fetch hangs without a network', ELIAS, 12, 48, 5, ['bug', 'git'], [ME], closed=True)]
pulls = [
    pull(62, "Force-push a rebased branch, but never over someone else's work", NOOR, 1, 0.4, 3, ['enhancement', 'git'], [NOOR], head='feat/force-push', review='REVIEW_REQUIRED', asked=[ME]),
    pull(63, 'Wait for the last frames before hiding', ME, 0.2, 0.8, 1, ['bug', 'performance'], [ME], head='fix/hotkey-after-hide', review='APPROVED'),
    pull(59, 'Submit all review comments together', ME, 3, 4, 5, ['enhancement', 'github'], [ME], head='feat/review-drafts', checks='PENDING', asked=[TOM]),
    pull(54, 'Read the config as one value', TOM, 9, 24, 7, ['settings'], [TOM], head='refactor/settings-file', review='CHANGES_REQUESTED', checks='FAILURE'),
    pull(53, 'Describe the keys in the README', ELIAS, 10, 36, 2, ['docs'], head='docs/keys', review='APPROVED', fork=True),
    pull(50, 'Highlight the word under the cursor', PRIYA, 12, 72, 4, ['enhancement', 'keyboard'], head='feat/word-highlight', review='REVIEW_REQUIRED', asked=[ME], fork=True),
    pull(48, 'Fold unchanged files in the tree', NOOR, 14, 144, 0, ['enhancement'], head='feat/fold-tree', draft=True),
    pull(46, 'Resolve discussions in place', ME, 15, 48, 3, ['enhancement', 'github'], closed=True, head='feat/resolve', review='APPROVED', merged=True)]


def answer(name, *values):
    write(f'{WORK}/github/{name}', '\n'.join(json.dumps(v) for v in values))


for name, items, folder in ('issues', issues, ''), ('pulls', pulls, '/pulls'):
    items.sort(key=lambda i: -i['updated'])
    stamp = lambda i: time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime(i['updated']))
    total = sum(not i['closed'] for i in items)
    answer(name, dict(me=ME, total=total, next='', newest=stamp(items[0]), oldest=stamp(items[-1]), found=[dict(issue=i, body=i['title']) for i in items]))
    # Bunkai only keeps closed ones that it knew when they were open, so it has to have a copy already.
    write(f'{CACHE}/github.com__mjanssen__bunkai{folder}/index.json', json.dumps(dict(me=ME, issues=items, since=stamp(items[0]), gen=1, full_at=NOW, total=total)))

answer('labels', *[dict(name=l, color=c) for l, c in LABELS.items()])
write(WORK + '/github/people', '\n'.join(FACES))

# The pull request that is opened: its changes, and a discussion on one line of them.
files = []
for line in git(force_push, 'diff', '--numstat', 'main', 'HEAD').splitlines():
    added, deleted, path = line.split('\t')
    patch = git(force_push, 'diff', 'main', 'HEAD', '--', path)
    status = {'A': 'added', 'D': 'removed', 'M': 'modified'}[git(force_push, 'diff', '--name-status', 'main', 'HEAD', '--', path)[0]]
    files.append(dict(path=path, status=status, added=int(added), deleted=int(deleted), patch=patch[patch.index('@@'):].rstrip('\n')))
answer('files', *files)
answer('commits', *[dict(zip(('sha', 'title'), l.split('\t'))) for l in git(force_push, 'log', '--reverse', '--format=%H%x09%s', 'main..HEAD').splitlines()])
line = after[GIT][:after[GIT].index('"--force-if-includes"')].count('\n') + 1
said = lambda author, hours, body: dict(author=author, face=face(author), created=int(NOW - hours * HOUR), body=body, what=f'on {GIT}:{line}',
                                        path=GIT, line=line, topic=1, start=int(NOW - 9 * HOUR))
answer('pulls-62', dict(
    issue=next(p for p in pulls if p['n'] == 62), next='', comments=[],
    body='After a rebase the branch on GitHub still has the old commits. `P` now replaces them, but never a commit that someone else pushed.',
    reviews=[said(PRIYA, 9, 'Is the lease not enough by itself?'),
             said(NOOR, 8, 'Not after a fetch: git then thinks you have seen the new commits. The second flag checks that they were really in this branch.')],
    detail=dict(added=sum(f['added'] for f in files), deleted=sum(f['deleted'] for f in files), files=len(files),
                checks=[dict(name=n, state='ok') for n in ('check', 'test', 'build')])))
