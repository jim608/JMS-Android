"""Keep early JMS builds out of the normal stable and prerelease feeds."""
import re
import stat
import subprocess

from jms_publication import ReleaseError


MARKER = 'lib/util/jms_edition.dart'


def _require_standard(text):
    # An absent file predates editions. Once present, only an unambiguous
    # literal declaration may opt the source into regular publication.
    text = text.removeprefix('\ufeff').replace('\r\n', '\n')
    # A declaration printed in a block comment or a multiline string is not live.
    code = re.sub(r'(?s)/\*.*?\*/|""".*?"""|' + "'''.*?'''", ' ', text)
    declarations = re.findall(r'^const bool jmsEarlyEdition = (true|false);$', code, re.M)
    if len(declarations) != 1 or len(re.findall(r'\bjmsEarlyEdition\b\s*=(?!=)', code)) != 1:
        raise ReleaseError('Missing or ambiguous JMS edition declaration in ' + MARKER)
    if declarations[0] == 'true':
        raise ReleaseError('Early JMS builds cannot use the stable or prerelease publisher')


def require_standard_worktree(root):
    path = root / MARKER
    try:
        mode = path.lstat().st_mode
    except FileNotFoundError:
        return
    if not stat.S_ISREG(mode):
        raise ReleaseError('Invalid JMS edition marker file')
    _require_standard(path.read_text(encoding='utf-8'))


def require_standard_source(commit, git):
    """Inspect the immutable App tree, including when publishing an ancestor build."""
    if not isinstance(commit, str) or not re.fullmatch('[0-9a-f]{40}', commit):
        raise ReleaseError('JMS edition verification requires a full source commit')
    options = ('--no-replace-objects', '--no-lazy-fetch')
    try:
        entry = git(*options, 'ls-tree', '--full-tree', commit, '--', MARKER)
        if entry == '':
            return  # Only a successful, empty tree lookup establishes historical absence.
        blob = re.fullmatch(r'100(?:644|755) blob ([0-9a-f]{40})\t' + re.escape(MARKER) + r'\n?', entry)
        if not blob:
            raise ReleaseError('Invalid JMS edition marker in source tree')
        _require_standard(git(*options, 'cat-file', 'blob', blob[1]))
    except (subprocess.CalledProcessError, UnicodeError) as error:
        raise ReleaseError('Cannot read the JMS edition from the source commit') from error
