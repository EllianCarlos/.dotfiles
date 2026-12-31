#!/usr/bin/env python3
"""Get bank files from Gmail and remove their PDF passwords, on this computer only.

  bankfiles check            what is installed, and what is in the folder
  bankfiles fetch [--days 40] [--email me@gmail.com]     you run it: asks for a Gmail app password (hidden)
  bankfiles scan  [--days 40]     lists files in Downloads that look like bank files
  bankfiles add FILE [FILE ...]   copies files into the inbox
  bankfiles unlock           you run it: asks for the PDF password (hidden)
  bankfiles pack             makes one zip of the open files
  bankfiles clean            deletes the open copies and the zip, not the locked originals
  bankfiles install          copies this program to ~/.local/bin/bankfiles

Folder: ~/bank-files (or BANK_FILES), with inbox/ for the originals and ready/ for the open copies.
Passwords are typed at a hidden prompt. They are never a command argument, never saved and never printed.
fetch and unlock refuse to run without a real terminal, so a program such as Claude cannot run them for you.
It needs Python 3.8 or later and qpdf 10.2 or later. Nothing else.
"""
import argparse, email, email.policy, email.utils, getpass, hashlib, imaplib, json, os, re, shutil, stat, subprocess, sys, time, zipfile
from pathlib import Path

HOME = Path(os.environ.get('BANK_FILES', Path.home() / 'bank-files')); INBOX, READY, STATE = HOME / 'inbox', HOME / 'ready', HOME / 'state.json'
SENDERS = {   # only these exact addresses; the name becomes the start of the file name
    'faturabradescard@infobradesco.com.br': 'amazon-card', 'meualelo@alelo.com.br': 'alelo', 'todomundo@nubank.com.br': 'nubank',
    'faturadigital@itaupersonnalite.com.br': 'itau-personnalite-card'}
TYPES = {'.pdf', '.csv', '.xlsx'}
LOOKS = re.compile(r'fatura|extrato|nubank|alelo|wise|ita[uú]|bradescard|statement|sharefile|balance', re.I)

def folder():
    for d in (HOME, INBOX, READY): d.mkdir(parents=True, exist_ok=True); os.chmod(d, 0o700)
    if str(HOME.resolve()).startswith('/mnt/'): print('WARNING: this folder is on a Windows drive, so other programs of this computer can read it. Use a folder in your Linux home.')
def state(): return json.loads(STATE.read_text()) if STATE.exists() else {}
def save(s): STATE.write_text(json.dumps(s, indent=1)); os.chmod(STATE, 0o600)
def put(data, name):
    """Save a file in the inbox, one time only."""
    h = hashlib.sha256(data).hexdigest(); s = state()
    if h in s: return None
    p = INBOX / name; n = 2
    while p.exists(): p = INBOX / f'{Path(name).stem}-{n}{Path(name).suffix}'; n += 1
    fd = os.open(p, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, 'wb') as f: f.write(data)
    s[h] = {'name': p.name, 'status': 'new'}; save(s); return p

def terminal():
    if not (sys.stdin.isatty() and sys.stderr.isatty()):
        sys.exit('STOP: this step asks for a password, so it needs your own terminal window.\nOpen a new terminal (not Claude, and not its "!" mode) and run the same command there.')

def qpdf():
    x = shutil.which('qpdf')
    if not x: return None, 'not installed'
    v = re.search(r'(\d+)\.(\d+)', subprocess.run([x, '--version'], capture_output=True, text=True).stdout); return x, v and (int(v[1]), int(v[2]))
def need_qpdf():
    x, v = qpdf()
    if x and v and v >= (10, 2): return x
    how = 'NixOS: nix-shell -p qpdf   (then run bankfiles again in that shell)' if shutil.which('nix-shell') else 'Ubuntu, Debian and WSL: sudo apt install qpdf' if shutil.which('apt') else 'Fedora: sudo dnf install qpdf' if shutil.which('dnf') else 'Arch: sudo pacman -S qpdf' if shutil.which('pacman') else 'see https://qpdf.org'
    sys.exit(f'qpdf 10.2 or later is necessary ({"found " + ".".join(map(str, v)) if x and v else "not found"}).\n{how}')
def locked(x, p): return subprocess.run([x, '--requires-password', str(p)], capture_output=True).returncode == 0   # 0 locked, 2 open, 3 opens without a password

def tries(typed):
    """Banks use the first digits of the CPF or a birth date. From a full CPF, use the first 3 to 6 digits too."""
    d = re.sub(r'[.\-/ ]', '', typed); out = [typed, d]
    if re.fullmatch(r'\d{11}', d): out += [d[:n] for n in (5, 6, 4, 3)]
    return list(dict.fromkeys(t for t in out if t))

def cmd_check(a):
    folder(); x, v = qpdf(); s = state(); print('Python', sys.version.split()[0]); print('qpdf', '.'.join(map(str, v)) if x and v else 'not installed', '' if x and v and v >= (10, 2) else '-> necessary: 10.2 or later'); print('Folder', HOME)
    print('New files:', sum(r['status'] == 'new' for r in s.values())); show(s)
def show(s):
    for r in sorted(s.values(), key=lambda r: r['name']): print(f"  {r['status']:7} {r['name']}")

def cmd_fetch(a):
    terminal(); folder(); user = a.email or input('Gmail address: ').strip()
    print('Use a Google app password, not your normal password: https://myaccount.google.com/apppasswords')
    pw = getpass.getpass('App password (hidden): ').replace(' ', '')
    if not pw: sys.exit('Nothing typed.')
    try: m = imaplib.IMAP4_SSL('imap.gmail.com'); m.login(user, pw)
    except imaplib.IMAP4.error: sys.exit('Gmail refused the sign-in. An app password has 16 letters and needs 2-Step Verification in your Google account.')
    finally: pw = None
    try:
        box = next((re.search(rb'"([^"]+)"\s*$', l)[1].decode() for l in m.list()[1] if l and b'\\All' in l), 'INBOX')
        if m.select(f'"{box}"', readonly=True)[0] != 'OK': sys.exit('Cannot open the mailbox.')   # read-only: no message changes
        new = 0
        for sender, source in SENDERS.items():
            ok, r = m.uid('SEARCH', 'X-GM-RAW', f'"from:{sender} has:attachment newer_than:{int(a.days)}d"'); ids = r[0].split() if ok == 'OK' and r and r[0] else []; got = 0
            for i in ids:
                raw = next((x[1] for x in m.uid('FETCH', i, '(BODY.PEEK[])')[1] if isinstance(x, tuple)), None)
                if not raw: continue
                msg = email.message_from_bytes(raw, policy=email.policy.default)
                if email.utils.parseaddr(str(msg['From']))[1].lower() != sender: continue
                day = email.utils.parsedate_to_datetime(str(msg['Date'])).strftime('%Y-%m-%d')
                for part in msg.iter_attachments():
                    ext = Path(part.get_filename() or '').suffix.lower(); data = part.get_payload(decode=True)
                    if ext in TYPES and data and put(data, f'{source}_{day}{ext}'): got += 1
            new += got; print(f'{source}: {len(ids)} messages, {got} new files')
    finally:
        try: m.logout()
        except Exception: pass
    print(f'{new} new files. Next: bankfiles unlock')

def places():
    p = [Path.home() / 'Downloads', Path.home() / 'Transferências']
    try: p += [u / 'Downloads' for u in Path('/mnt/c/Users').iterdir() if u.name not in ('Public', 'Default', 'All Users', 'Default User')]
    except OSError: pass
    return [x for x in p if os.path.isdir(x)]
def cmd_scan(a):
    old = time.time() - a.days * 86400; n = 0
    for d in places():
        try: files = sorted(d.iterdir())
        except OSError: continue
        for f in files:
            if f.is_file() and f.suffix.lower() in TYPES and f.stat().st_mtime > old and (LOOKS.search(f.name) or f.suffix.lower() == '.xlsx'): print(f); n += 1
    print(f'{n} files. Copy the correct ones: bankfiles add "FILE" "FILE"')
def cmd_add(a):
    folder()
    for f in map(Path, a.files):
        if not f.is_file() or f.suffix.lower() not in TYPES: print('skipped (not a PDF, CSV or xlsx file):', f); continue
        p = put(f.read_bytes(), re.sub(r'[^\w.-]+', '_', f.name)); print('added:' if p else 'already here:', p.name if p else f.name)

def cmd_unlock(a):
    folder(); s = state(); new = {h: r for h, r in s.items() if r['status'] == 'new' and (INBOX / r['name']).exists()}
    if not new: print('No new files.'); return
    x = need_qpdf() if any(r['name'].lower().endswith('.pdf') for r in new.values()) else None; wait = []
    for h, r in new.items():
        p = INBOX / r['name']
        if p.suffix.lower() == '.pdf' and locked(x, p): wait.append(h)
        else:
            if p.suffix.lower() != '.pdf' or subprocess.run([x, '--decrypt', str(p), str(READY / p.name)], capture_output=True).returncode not in (0, 3): shutil.copyfile(p, READY / p.name)   # some PDF files open freely but do not allow copying
            os.chmod(READY / p.name, 0o600); r['status'] = 'ready'
    save(s); count = lambda n: f'{n} locked file' + ('s' if n != 1 else '')
    if wait: terminal(); print(count(len(wait)) + ':'); [print('  ', s[h]['name']) for h in wait]; print('\nType the password of any of them. It is hidden, and it is not saved.\nAmazon card, Itaú Personnalité: the first digits of your CPF. You can also type the full CPF: this program then tries its first digits.')
    known = []
    while wait:
        t = getpass.getpass(f'Password ({count(len(wait))}, Enter to stop): ')
        if not t: break
        known = tries(t); done = []
        for h in wait:
            p = INBOX / s[h]['name']; out = READY / p.name
            for k in known:
                r = subprocess.run([x, '--password-file=-', '--decrypt', str(p), str(out)], input=k + '\n', capture_output=True, text=True)   # the password goes through a pipe, not through the command line
                if r.returncode in (0, 3) and out.exists() and not locked(x, out): os.chmod(out, 0o600); s[h]['status'] = 'ready'; done.append(h); print('  open:', p.name); break
                if out.exists(): out.unlink()
        wait = [h for h in wait if h not in done]; save(s)
        if not done: print('  This password does not open any of them.')
    known = t = None
    print(f"Ready: {sum(r['status'] == 'ready' for r in s.values())} files in {READY}" + (f'. Still locked: {len(wait)}' if wait else '')); print('Next: go back to Claude, or run: bankfiles pack')

def cmd_pack(a):
    folder(); files = sorted(f for f in READY.iterdir() if f.is_file()); z = HOME / 'bank-files.zip'
    if not files: sys.exit('No open files. Run: bankfiles unlock')
    fd = os.open(z, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, 'wb') as h, zipfile.ZipFile(h, 'w', zipfile.ZIP_DEFLATED) as o: [o.write(f, f.name) for f in files]
    print(f'{len(files)} files -> {z}'); [print('  ', f.name) for f in files]
def cmd_clean(a):
    files = [f for f in READY.iterdir() if f.is_file()] if READY.is_dir() else []; z = HOME / 'bank-files.zip'; files += [z] if z.exists() else []
    if not files: print('Nothing to delete.'); return
    [print('  ', f) for f in files]
    if not a.yes:
        terminal()
        if input(f'Delete these {len(files)} open copies? The originals stay in {INBOX}. Type yes: ').strip().lower() != 'yes': sys.exit('Nothing was deleted.')
    [f.unlink() for f in files]; s = state()
    for r in s.values(): r['status'] = 'done' if r['status'] == 'ready' else r['status']
    save(s); print(f'{len(files)} files deleted.')
def cmd_install(a):
    d = Path.home() / '.local' / 'bin'; d.mkdir(parents=True, exist_ok=True); t = d / 'bankfiles'; shutil.copyfile(__file__, t); os.chmod(t, 0o755)
    print('Installed:', t); print('Run it as: bankfiles' if str(d) in os.environ.get('PATH', '').split(':') else f'Run it as: {t}   (this folder is not in your PATH)')

if __name__ == '__main__':
    p = argparse.ArgumentParser(prog='bankfiles', description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter); q = p.add_subparsers(dest='cmd', required=True)
    for c in ('check', 'fetch', 'scan', 'add', 'unlock', 'pack', 'clean', 'install'):
        x = q.add_parser(c); x.set_defaults(f=globals()['cmd_' + c])
        if c in ('fetch', 'scan'): x.add_argument('--days', type=int, default=40)
        if c == 'fetch': x.add_argument('--email', default='')
        if c == 'add': x.add_argument('files', nargs='+')
        if c == 'clean': x.add_argument('--yes', action='store_true')
    a = p.parse_args(); os.umask(0o077)
    try: a.f(a)
    except KeyboardInterrupt: sys.exit('\nStopped.')
