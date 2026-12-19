"""Desktop platform gates using the shared draft/upload/verify publisher."""
import configparser
import json
import io
import hashlib
import os
import shutil
import re
import subprocess
import tarfile
import tempfile
import zipfile
from functools import partial
from pathlib import Path, PurePosixPath

from jms_publication import (ROOT, Github, ReleaseError, sha256, save_json,
                             upload_complete_release, anonymous_download)
from check_jms_git_privacy import load_policy, scan_packages_cached, tree_entries
from jms_edition_publication import require_standard_source, require_standard_worktree
from jms_release_notes import release_body_for_candidate, release_notes_from_archive

REPOSITORIES = {'windows': 'jim608/JMS-Desktop', 'linux': 'jim608/JMS-Linux', 'web': 'jim608/JMS-Web'}
FLATPAK_WORKFLOW = '.github/workflows/jms-flatpak.yml'
MAX_CI_ARCHIVE_BYTES = 512 * 1024 * 1024
FLATPAK_BUILD_INPUTS = (
    'Dockerfile.linux', 'pubspec.*', '.fvmrc', 'lib', 'linux',
    'third_party', 'vendor', 'flatpak', 'assets', 'icons', 'LICENSE', 'l10n.yaml',
    '.dockerignore', '.gitattributes', '.gitmodules',
)
FLATPAK_BUILD_STEPS = ('建置鎖定的 Flutter Linux 來源', '建置原生依賴與 Flatpak')
FLATPAK_VERIFICATION_STEPS = ('在隔離帳號驗證真正的 Flatpak 沙箱', '封存相應來源與建置材料')
FLATPAK_SOURCE_BINDING_STEPS = (
    '核對已提交且已推送的共用來源', '核對驗證工具及未變更的 App／原生建置輸入',
)
FLATPAK_REQUIRED_LICENSES = (
    'jms/LICENSE', 'ffmpeg/COPYING.GPLv3', 'ffmpeg/LICENSE.md', 'libass/COPYING',
    'libplacebo/LICENSE', 'mpv/Copyright', 'mpv/LICENSE.GPL', 'mpv/LICENSE.LGPL',
    'uchardet/COPYING', 'ffnvcodec/nvEncodeAPI.h',
)


def release_tag(record):
    version = record.get('versionName')
    code = record.get('versionCode')
    if not isinstance(version, str) or not version or type(code) is not int or code < 0:
        raise ReleaseError('Invalid release version identity')
    default = 'v' + version
    tag = record.get('releaseTag', default)
    if tag not in (default, default + '+' + str(code)):
        raise ReleaseError('Release tag must match the exact application version')
    return tag


def validate_web_inventory(directory):
    record = json.loads((directory / 'web-publication.json').read_text(encoding='utf-8'))
    if record['repository'] != REPOSITORIES['web'] or record['platform'] != 'web':
        raise ReleaseError('Web repository/platform mismatch')
    if record['sourceRepository'] != 'jim608/JMS-Android' or not re.fullmatch('[a-f0-9]{40}', record['sourceCommit']):
        raise ReleaseError('Invalid Web source identity')
    version = re.search(r'^version:\s*([^+\s]+)\+(\d+)',
                       git('show', record['sourceCommit'] + ':pubspec.yaml'), re.M)
    if not version or (version[1], int(version[2])) != (record['versionName'], record['versionCode']):
        raise ReleaseError('Web version differs from source')
    expected_id = 'JMS-' + record['versionName'] + '-web-' + record['sourceCommit'][:12]
    if record['buildId'] != expected_id or record.get('validation', {}).get('container') is not True:
        raise ReleaseError('Web build identity or runtime evidence missing')
    files = {}
    for entry in record['assets']:
        name = entry['name']
        if Path(name).name != name or '/' in name or '\\' in name or name in files:
            raise ReleaseError('Invalid Web asset name')
        path = directory / name
        if not path.is_file() or path.stat().st_size != entry['size'] or sha256(path) != entry['sha256']:
            raise ReleaseError('Web asset differs from reviewed inventory')
        files[name] = {'path': str(path), 'size': entry['size'], 'sha256': entry['sha256']}
    required = {record['webArchive'], record['sourceArchive'], 'source.json', 'SHA256SUMS.txt', 'RELEASE_NOTES.md'}
    if not required.issubset(files):
        raise ReleaseError('Web release is incomplete')
    identity = json.loads((directory / 'source.json').read_text(encoding='utf-8'))
    for field in ('platform', 'versionName', 'versionCode', 'sourceCommit', 'sourceRepository', 'buildId'):
        if identity.get(field) != record[field]:
            raise ReleaseError('Web source record differs from release')
    with zipfile.ZipFile(directory / record['webArchive']) as bundle:
        if expected_id.encode() not in bundle.read('main.dart.js'):
            raise ReleaseError('Web executable has another build identity')
        for name in ('index.html', 'flutter_bootstrap.js', 'assets/NOTICES'):
            if name not in bundle.namelist():
                raise ReleaseError('Web runtime or dependency licenses missing')
    verify_source_archive(directory / record['sourceArchive'], record['sourceCommit'])
    privacy = scan_packages_cached([entry['path'] for entry in files.values()], load_policy(),
                                   ROOT / git('rev-parse', '--git-path', 'jms-privacy-cache'))
    if not privacy['accepted']:
        raise ReleaseError('Web release privacy review required')
    return record, files


def git(*args, cwd=ROOT, strip=True):
    text = subprocess.check_output(['git', *args], cwd=cwd, stderr=subprocess.PIPE).decode()
    return text.strip() if strip else text


def verify_source_archive(path, commit):
    entries = tree_entries(commit)
    blobs = [(name, oid) for name, (kind, oid) in entries.items() if kind == 'blob']
    result = subprocess.run(['git', 'cat-file', '--batch'], cwd=ROOT,
        input=('\n'.join(oid for _, oid in blobs) + '\n').encode(), capture_output=True, check=True)
    stream = io.BytesIO(result.stdout)
    with zipfile.ZipFile(path) as archive:
        for name, oid in blobs:
            header = stream.readline().split()
            if len(header) != 3 or header[0].decode() != oid or header[1] != b'blob':
                raise ReleaseError('Invalid source verification stream')
            data = stream.read(int(header[2]))
            stream.read(1)
            if hashlib.sha256(archive.read('JMS/' + name)).digest() != hashlib.sha256(data).digest():
                raise ReleaseError('Complete source archive differs from committed source')
        for name, (kind, oid) in entries.items():
            if kind == 'commit':
                marker = json.loads(archive.read('JMS/' + name + '/JMS_SUBMODULE_SOURCE.json'))
                if marker.get('commit') != oid or not any(member.startswith('JMS/' + name + '/') and not member.endswith('JMS_SUBMODULE_SOURCE.json') for member in archive.namelist()):
                    raise ReleaseError('Pinned submodule source missing')


def validate_inventory(directory, platform):
    record = json.loads((directory / 'desktop-publication.json').read_text(encoding='utf-8-sig'))
    if platform == 'linux' and record.get('packageFormat') == 'flatpak':
        return validate_flatpak_inventory(directory, record)
    if record['repository'] != REPOSITORIES[platform] or record['platform'] != platform + '-x64':
        raise ReleaseError('Desktop repository/platform mismatch')
    if not re.fullmatch(r'[a-f0-9]{40}', record['sourceCommit']):
        raise ReleaseError('Invalid shared source commit')
    if record['sourceRepository'] != 'jim608/JMS-Android':
        raise ReleaseError('Unexpected shared source repository')
    review = record['nativeReview']
    if review['platform'] != record['platform'] or review.get('missing') != []:
        raise ReleaseError('Platform native materials are incomplete')
    if not review.get('materials') or not record.get('validation', {}).get('launch'):
        raise ReleaseError('Native materials and actual launch verification are required')
    files = {}
    policy = load_policy()
    for entry in record['assets']:
        name = entry['name']
        if Path(name).name != name or '/' in name or '\\' in name or name in files:
            raise ReleaseError('Unsafe or duplicate asset name')
        path = directory / name
        if not path.is_file() or path.stat().st_size != entry['size'] or sha256(path) != entry['sha256']:
            raise ReleaseError('Prepared asset changed: ' + name)
        files[name] = {'path': str(path), 'size': entry['size'], 'sha256': entry['sha256']}
    portable = f'JMS-Windows-{record["versionName"]}-x64-portable.zip' if platform == 'windows' else f'JMS-Linux-{record["versionName"]}-x64.tar.gz'
    internal_portable = None
    if platform == 'windows':
        distribution = record.get('distribution')
        if distribution not in (None, 'installer-only'):
            raise ReleaseError('Unknown Windows distribution policy')
        if distribution == 'installer-only':
            if portable in files:
                raise ReleaseError('Installer-only release must not publish a portable package')
            evidence = record.get('internalPortable')
            if (not isinstance(evidence, dict) or set(evidence) != {'name', 'size', 'sha256'}
                    or evidence['name'] != portable or type(evidence['size']) is not int
                    or evidence['size'] <= 0 or not isinstance(evidence['sha256'], str)
                    or not re.fullmatch('[a-f0-9]{64}', evidence['sha256'])):
                raise ReleaseError('Internal portable evidence is incomplete')
            internal_portable = directory / portable
            if (internal_portable.is_symlink() or not internal_portable.is_file()
                    or internal_portable.stat().st_size != evidence['size']
                    or sha256(internal_portable) != evidence['sha256']):
                raise ReleaseError('Internal portable evidence changed')
        elif 'internalPortable' in record:
            raise ReleaseError('Unexpected internal portable evidence')
    privacy_paths = [entry['path'] for entry in files.values()]
    if internal_portable is not None:
        privacy_paths.append(str(internal_portable))
    privacy = scan_packages_cached(privacy_paths, policy,
                                   ROOT / git('rev-parse', '--git-path', 'jms-privacy-cache'))
    if not privacy['accepted']:
        raise ReleaseError('Release asset privacy review required')
    update_name = 'update.json' if platform == 'windows' else 'update-linux.json'
    if update_name not in files or 'SHA256SUMS.txt' not in files:
        raise ReleaseError('Missing platform update metadata/checksums')
    update = json.loads((directory / update_name).read_text(encoding='utf-8-sig'))
    for field in ('platform', 'versionName', 'versionCode', 'sourceCommit', 'buildId'):
        if update[field] != record[field]:
            raise ReleaseError('Update metadata differs from build: ' + field)
    for field in ('installer', 'source'):
        item = update[field]
        if item['name'] not in files or any(files[item['name']][key] != item[key] for key in ('size', 'sha256')):
            raise ReleaseError('Update asset binding mismatch')
    if not all(name in files for name in review['materials']):
        raise ReleaseError('Native material archive missing from release')
    if portable not in files and internal_portable is None:
        raise ReleaseError('Portable package is required')
    if platform == 'linux':
        with tarfile.open(directory / portable, 'r:gz') as archive:
            binaries = {member.name.removeprefix('JMS/'): hashlib.sha256(archive.extractfile(member).read()).hexdigest()
                        for member in archive if member.isfile() and member.name.endswith('.so')}
    else:
        with zipfile.ZipFile(internal_portable or directory / portable) as archive:
            binaries = {name.split('/', 1)[-1]: hashlib.sha256(archive.read(name)).hexdigest()
                        for name in archive.namelist() if name.lower().endswith('.dll')}
    if not binaries or binaries != review.get('binaries'):
        raise ReleaseError('Native review is not bound to the actual portable binary set')
    if platform == 'linux':
        with tarfile.open(directory / update['installer']['name'], 'r:xz') as archive:
            info = archive.extractfile('.PKGINFO').read().decode()
            for field, value in {'pkgname': 'jms', 'arch': 'x86_64', 'pkgver': update['packageVersion']}.items():
                if re.findall(r'^' + field + r' = (.+)$', info, re.M) != [value]:
                    raise ReleaseError('Actual pacman identity differs from update metadata')
            built = json.load(archive.extractfile('opt/jms/JMS_BUILD_INFO.json'))
        for field in ('versionName', 'versionCode', 'platform', 'sourceCommit', 'buildId'):
            if built[field] != record[field]:
                raise ReleaseError('Actual Linux package differs from release record')
    with zipfile.ZipFile(directory / update['source']['name']) as archive:
        if archive.read('JMS/lib/main.dart') != subprocess.check_output(
                ['git', 'show', record['sourceCommit'] + ':lib/main.dart'], cwd=ROOT):
            raise ReleaseError('Complete shared source archive is missing or mismatched')
        version = re.search(rb'^version:\s*(\S+)', archive.read('JMS/pubspec.yaml'), re.M)
        if not version or version[1].decode() != record['versionName'] + '+' + str(record['versionCode']):
            raise ReleaseError('Source version differs from release')
    verify_source_archive(directory / update['source']['name'], record['sourceCommit'])
    checksums = (directory / 'SHA256SUMS.txt').read_text(encoding='ascii').splitlines()
    expected_checksums = {entry['sha256'] + '  ' + name for name, entry in files.items() if name != 'SHA256SUMS.txt'}
    if set(checksums) != expected_checksums or len(checksums) != len(expected_checksums):
        raise ReleaseError('Checksum inventory is incomplete or ambiguous')
    return record, files


def prepared_assets(directory, record):
    files = {}
    for entry in record['assets']:
        name = entry['name']
        if (not isinstance(name, str) or not name or Path(name).name != name
                or '/' in name or '\\' in name or name in files):
            raise ReleaseError('Unsafe or duplicate asset name')
        path = directory / name
        if (not path.is_file() or path.stat().st_size != entry['size']
                or sha256(path) != entry['sha256']):
            raise ReleaseError('Prepared asset changed: ' + name)
        files[name] = {'path': str(path), 'size': entry['size'], 'sha256': entry['sha256']}
    return files


def verify_flatpak_verification_inputs(source, verification):
    if not isinstance(verification, str) or not re.fullmatch('[a-f0-9]{40}', verification):
        raise ReleaseError('Invalid Flatpak verification commit')
    if source != verification:
        try:
            git('merge-base', '--is-ancestor', source, verification, cwd=ROOT)
            changed = git('diff', '--name-only', source, verification, '--',
                          *FLATPAK_BUILD_INPUTS, cwd=ROOT)
        except subprocess.CalledProcessError as error:
            raise ReleaseError('Flatpak verification commit is not descended from App source') from error
        if changed:
            raise ReleaseError('Flatpak verification commit changes candidate build inputs')


def flatpak_ci_run(github, run_id, head, conclusion):
    prefix = 'repos/jim608/JMS-Android/actions/'
    run = github.api(prefix + 'runs/' + str(run_id))
    if (run.get('id') != run_id or run.get('status') != 'completed'
            or run.get('conclusion') != conclusion or run.get('head_branch') != 'jms'
            or run.get('head_sha') != head
            or run.get('path') != FLATPAK_WORKFLOW
            or run.get('event') not in ('push', 'workflow_dispatch')
            or run.get('repository', {}).get('full_name') != 'jim608/JMS-Android'
            or run.get('head_repository', {}).get('full_name') != 'jim608/JMS-Android'):
        raise ReleaseError('Flatpak CI run is not a successful pinned JMS build')
    return run


def flatpak_ci_steps(github, run_id, required, conclusion):
    listing = github.api(f'repos/jim608/JMS-Android/actions/runs/{run_id}/jobs?per_page=100')
    jobs = listing.get('jobs', [])
    if listing.get('total_count', 101) > 100 or len(jobs) != 1:
        raise ReleaseError('Flatpak CI job inventory is missing or ambiguous')
    job = jobs[0]
    if (job.get('name') != 'flatpak' or job.get('run_id') != run_id
            or job.get('status') != 'completed' or job.get('conclusion') != conclusion):
        raise ReleaseError('Flatpak CI job identity differs')
    for name in required:
        steps = [step for step in job.get('steps', []) if step.get('name') == name]
        if (len(steps) != 1 or steps[0].get('status') != 'completed'
                or steps[0].get('conclusion') != 'success'):
            raise ReleaseError('Flatpak CI required step did not succeed: ' + name)


def flatpak_ci_artifact(github, run_id, name, head):
    prefix = 'repos/jim608/JMS-Android/actions/'
    listing = github.api(prefix + 'runs/' + str(run_id) + '/artifacts?per_page=100')
    if listing.get('total_count', 101) > 100:
        raise ReleaseError('Flatpak CI artifact inventory exceeds inspection limit')
    matches = [entry for entry in listing.get('artifacts', [])
               if entry.get('name') == name]
    if len(matches) != 1:
        raise ReleaseError('Flatpak CI artifact is missing or ambiguous')
    artifact = matches[0]
    digest = artifact.get('digest', '')
    identity = artifact.get('workflow_run', {})
    if (artifact.get('expired') is not False or type(artifact.get('id')) is not int or artifact['id'] <= 0
            or not 0 < artifact.get('size_in_bytes', 0) <= MAX_CI_ARCHIVE_BYTES
            or not re.fullmatch(r'sha256:[a-f0-9]{64}', digest)
            or identity.get('id') != run_id or identity.get('head_branch') != 'jms'
            or identity.get('head_sha') != head):
        raise ReleaseError('Flatpak CI artifact provenance is incomplete')
    return artifact


def download_flatpak_ci_artifact(github, artifact, downloaded):
    prefix = 'repos/jim608/JMS-Android/actions/'
    # API identity, run/steps and member binding checks still run in the caller.
    # The optional cache is untrusted: both it and the copied output must match
    # the authenticated GitHub artifact digest/size. No cached verdict is used.
    digest = artifact.get('digest', '')
    if (not re.fullmatch(r'sha256:[a-f0-9]{64}', digest)
            or type(artifact.get('size_in_bytes')) is not int
            or not 0 < artifact['size_in_bytes'] <= MAX_CI_ARCHIVE_BYTES):
        raise ReleaseError('Invalid Flatpak CI artifact metadata')
    cache_root = os.environ.get('JMS_CI_ARTIFACT_CACHE')
    cached = Path(cache_root) / (digest.removeprefix('sha256:') + '.zip') if cache_root else None
    if cached is not None and (cached.exists() or cached.is_symlink()):
        if (cached.is_symlink() or not cached.is_file()
                or cached.stat().st_size != artifact['size_in_bytes']
                or sha256(cached) != digest.removeprefix('sha256:')):
            raise ReleaseError('Cached Flatpak CI archive differs from GitHub metadata')
        shutil.copyfile(cached, downloaded)
    else:
        with downloaded.open('wb') as output:
            try:
                result = subprocess.run(['rtk', 'proxy', str(github.executable), 'api',
                    prefix + 'artifacts/' + str(artifact['id']) + '/zip'], cwd=ROOT,
                    env=github.environment, stdout=output, stderr=subprocess.PIPE, timeout=600)
            except subprocess.TimeoutExpired as error:
                raise ReleaseError('Flatpak CI artifact download timed out') from error
        if result.returncode != 0:
            raise ReleaseError('Flatpak CI artifact download failed')
    if (downloaded.stat().st_size != artifact['size_in_bytes']
            or downloaded.stat().st_size > MAX_CI_ARCHIVE_BYTES
            or sha256(downloaded) != artifact['digest'].removeprefix('sha256:')):
        raise ReleaseError('Flatpak CI artifact digest differs from GitHub metadata')


def flatpak_ci_archive_names(archive):
    names = archive.namelist()
    if len(names) != len(set(names)) or len(names) > 200000:
        raise ReleaseError('Flatpak CI archive has duplicate or excessive members')
    if any('\\' in name or PurePosixPath(name).is_absolute()
           or '..' in PurePosixPath(name).parts for name in names):
        raise ReleaseError('Unsafe Flatpak CI archive member')
    if sum(item.file_size for item in archive.infolist()) > 4 * 1024**3:
        raise ReleaseError('Flatpak CI archive expansion limit exceeded')
    return names


def flatpak_ci_json(archive, name):
    if name not in archive.namelist() or archive.getinfo(name).file_size > 1024 * 1024:
        raise ReleaseError('Flatpak CI identity evidence missing or excessive: ' + name)
    try:
        result = json.loads(archive.read(name))
    except (ValueError, UnicodeError) as error:
        raise ReleaseError('Invalid Flatpak CI identity evidence') from error
    if not isinstance(result, dict):
        raise ReleaseError('Invalid Flatpak CI identity evidence')
    return result


def verify_flatpak_native_origin(github, record, files):
    ci = record['flatpak']['ci']
    run_id = ci['nativeBuildRunId']
    origin = ci.get('nativeBuildOrigin', {})
    allowed = {'schemaVersion', 'sourceCommit', 'buildId', 'runId', 'artifactId',
               'artifactName', 'artifactDigest', 'bundle', 'bundleMember'}
    if (not isinstance(origin, dict) or set(origin) != allowed or origin.get('schemaVersion') != 1
            or type(run_id) is not int or run_id <= 0 or run_id == ci['runId']
            or origin.get('runId') != run_id or origin.get('sourceCommit') != record['sourceCommit']
            or origin.get('buildId') != record['buildId']):
        raise ReleaseError('Flatpak native build origin identity differs')
    run = flatpak_ci_run(github, run_id, record['sourceCommit'], 'failure')
    flatpak_ci_steps(github, run_id, FLATPAK_BUILD_STEPS, 'failure')
    attempt = run.get('run_attempt')
    if type(attempt) is not int or attempt <= 0:
        raise ReleaseError('Flatpak native build attempt is missing')
    name = f'jms-flatpak-failure-{record["sourceCommit"]}-{attempt}'
    artifact = flatpak_ci_artifact(github, run_id, name, record['sourceCommit'])
    bundle = record['flatpak']['bundle']
    member_name = 'candidate/' + bundle
    expected = {'name': bundle, 'size': files[bundle]['size'], 'sha256': files[bundle]['sha256']}
    if (origin.get('artifactId') != artifact['id'] or origin.get('artifactName') != name
            or origin.get('artifactDigest') != artifact['digest']
            or origin.get('bundle') != expected or origin.get('bundleMember') != member_name):
        raise ReleaseError('Flatpak native build artifact binding differs')
    with tempfile.TemporaryDirectory(prefix='jms-flatpak-native-ci-') as temporary:
        downloaded = Path(temporary) / 'artifact.zip'
        download_flatpak_ci_artifact(github, artifact, downloaded)
        with zipfile.ZipFile(downloaded) as archive:
            names = flatpak_ci_archive_names(archive)
            if [name for name in names if name.endswith('.flatpak')] != [member_name]:
                raise ReleaseError('Flatpak native build bundle member is missing or ambiguous')
            member = archive.getinfo(member_name)
            if member.file_size != expected['size'] or member.file_size > MAX_CI_ARCHIVE_BYTES:
                raise ReleaseError('Flatpak native build bundle size differs')
            with archive.open(member) as stream:
                if hashlib.file_digest(stream, 'sha256').hexdigest() != expected['sha256']:
                    raise ReleaseError('Flatpak candidate differs from original native build bundle')


def verify_flatpak_ci(record, files):
    """Verify original binary and later validation without rebinding the App source."""
    ci = record['flatpak']['ci']
    run_id = ci.get('runId')
    verification = ci.get('verificationCommit', record['sourceCommit'])
    resumed = ci.get('nativeBuildRunId') is not None
    if (type(run_id) is not int or run_id <= 0
            or ci.get('artifactName') != 'jms-flatpak-' + record['sourceCommit']
            or (not resumed and ci.get('nativeBuildOrigin') is not None)):
        raise ReleaseError('Invalid Flatpak CI identity')
    verify_flatpak_verification_inputs(record['sourceCommit'], verification)
    github = Github(repository='jim608/JMS-Android')
    flatpak_ci_run(github, run_id, verification, 'success')
    required_steps = FLATPAK_VERIFICATION_STEPS
    if not resumed:
        required_steps += FLATPAK_BUILD_STEPS
        if verification != record['sourceCommit']:
            required_steps += FLATPAK_SOURCE_BINDING_STEPS
    flatpak_ci_steps(github, run_id, required_steps, 'success')
    artifact = flatpak_ci_artifact(github, run_id, ci['artifactName'], verification)
    digest = artifact['digest']
    required = {record['flatpak'][field] for field in
                ('bundle', 'payload', 'receipt', 'buildManifest', 'nativeSources', 'source')}
    required.update(record['nativeReview']['materials'])
    with tempfile.TemporaryDirectory(prefix='jms-flatpak-ci-') as temporary:
        downloaded = Path(temporary) / 'artifact.zip'
        download_flatpak_ci_artifact(github, artifact, downloaded)
        with zipfile.ZipFile(downloaded) as archive:
            names = flatpak_ci_archive_names(archive)
            for name in required:
                if name not in files or name not in names:
                    raise ReleaseError('Flatpak asset missing from pinned CI artifact: ' + name)
                member = archive.getinfo(name)
                if member.file_size != files[name]['size'] or member.file_size > MAX_CI_ARCHIVE_BYTES:
                    raise ReleaseError('Flatpak CI asset size differs: ' + name)
                with archive.open(member) as stream:
                    actual = hashlib.file_digest(stream, 'sha256').hexdigest()
                if actual != files[name]['sha256']:
                    raise ReleaseError('Flatpak candidate differs from pinned CI artifact: ' + name)
            runner = flatpak_ci_json(archive, 'runner-source.json')
            if (runner.get('SOURCE_COMMIT') != record['sourceCommit']
                    or runner.get('VERSION') != record['versionName']
                    or runner.get('BUILD_ID') != record['buildId']
                    or runner.get('GITHUB_RUN_ID') != str(run_id)
                    or runner.get('VERIFICATION_COMMIT', record['sourceCommit']) != verification
                    or (verification != record['sourceCommit'] and 'NATIVE_BUILD_RUN_ID' not in runner)
                    or runner.get('NATIVE_BUILD_RUN_ID', '') != (str(ci['nativeBuildRunId']) if resumed else '')):
                raise ReleaseError('Flatpak CI runner source/verification identity differs')
            if resumed:
                if flatpak_ci_json(archive, 'native-build-origin.json') != ci.get('nativeBuildOrigin'):
                    raise ReleaseError('Flatpak CI native origin receipt differs')
            elif 'native-build-origin.json' in names:
                raise ReleaseError('Fresh Flatpak CI artifact contains an unexpected native origin receipt')
    if resumed:
        verify_flatpak_native_origin(github, record, files)
    return digest.removeprefix('sha256:')



def flatpak_application_members(expected, payload_names):
    """Normalize only the historical empty deployment-lock inventory entry."""
    if 'files/.ref' not in expected:
        return expected
    if (expected['files/.ref'] != hashlib.sha256(b'').hexdigest()
            or 'files/.ref' in payload_names):
        raise ReleaseError('Unexpected Flatpak deployment lock in application evidence')
    return {name: digest for name, digest in expected.items() if name != 'files/.ref'}


def flatpak_release_branch(directory, record):
    # Up to build 83 the only signed distribution was the stable ref. New
    # candidates must carry the channel policy from the exact archived source.
    if record['versionCode'] < 84:
        return 'stable'
    try:
        with zipfile.ZipFile(directory / record['flatpak']['source']) as source:
            policy = json.loads(source.read('JMS/flatpak/jms-origin.json'))
            branch = policy['distributionBranch']
            recipe = source.read('JMS/flatpak/com.jim608.jms.yaml').decode('utf-8')
            if (branch in ('beta', 'stable') and policy['channels'][branch]['branch'] == branch
                    and re.findall(r'^branch:[ \t]*(\S+)[ \t]*$', recipe, re.M) == [branch]):
                return branch
    except (OSError, ValueError, TypeError, KeyError, zipfile.BadZipFile) as exc:
        raise ReleaseError('Cannot verify Flatpak channel from source') from exc
    raise ReleaseError('Flatpak distribution channel differs from its source manifest')


def verify_flatpak_payload(directory, record, files):
    flatpak = record['flatpak']
    receipt = json.loads((directory / flatpak['receipt']).read_text(encoding='utf-8'))
    branch = flatpak_release_branch(directory, record)
    identity = ('platform', 'packageFormat', 'versionName', 'versionCode', 'sourceCommit', 'buildId')
    if (receipt.get('schemaVersion') != 1 or receipt.get('applicationId') != 'com.jim608.jms'
            or receipt.get('architecture') != 'x86_64' or receipt.get('branch') != branch
            or not re.fullmatch(r'[a-f0-9]{64}', receipt.get('ostreeCommit', ''))
            or any(receipt.get(field) != record[field] for field in identity)
            or any(receipt.get('validation', {}).get(field) is not True for field in ('install', 'launch'))):
        raise ReleaseError('Flatpak installed deployment identity or runtime verification is incomplete')
    for field in ('bundle', 'payload'):
        binding = receipt.get(field, {})
        name = flatpak[field]
        if (binding.get('name') != name
                or any(binding.get(key) != files[name][key] for key in ('size', 'sha256'))):
            raise ReleaseError('Flatpak installed deployment is not bound to candidate assets')
    manifest = json.loads((directory / flatpak['buildManifest']).read_text(encoding='utf-8'))
    built = manifest.get('build', {})
    if record['versionCode'] >= 84:
        installed_ref = f'app/com.jim608.jms/x86_64/{branch}'
        if receipt.get('installedRef') != installed_ref or manifest.get('installedRef') != installed_ref:
            raise ReleaseError('Flatpak installed ref does not match the source distribution channel')
    if any(built.get(field) != record[field] for field in identity):
        raise ReleaseError('Flatpak build manifest differs from candidate identity')
    if (manifest.get('runtime') != receipt.get('runtime')
            or manifest.get('ostreeCommit') != receipt['ostreeCommit']
            or not re.fullmatch(r'org\.gnome\.Platform/x86_64/\d+', receipt.get('runtime', ''))
            or manifest.get('binaries') != record['nativeReview'].get('binaries')
            or manifest.get('outputs') != [receipt['bundle'], receipt['payload']]):
        raise ReleaseError('Flatpak manifest outputs, runtime or native binaries differ from installed receipt')
    expected = receipt.get('members')
    if not isinstance(expected, dict) or not expected:
        raise ReleaseError('Flatpak installed member inventory missing')
    actual = {}
    regular_sizes = {}
    binaries = {}
    names = set()
    built = None
    metadata = None
    applications = []
    total = 0
    with tarfile.open(directory / flatpak['payload'], 'r:gz') as archive:
        for member in archive:
            path = PurePosixPath(member.name)
            if (member.name in names or path.is_absolute() or '..' in path.parts
                    or path.as_posix() != member.name
                    or '\\' in member.name or member.islnk() or len(names) >= 200000):
                raise ReleaseError('Unsafe or duplicate Flatpak deployment member')
            names.add(member.name)
            if member.issym():
                target = PurePosixPath(member.linkname)
                if (target.is_absolute() or '\\' in member.linkname
                        or len(path.parent.parts) < sum(part == '..' for part in target.parts)):
                    raise ReleaseError('Flatpak deployment symlink escapes the application')
            elif member.isfile():
                total += member.size
                if member.size > MAX_CI_ARCHIVE_BYTES or total > 4 * 1024**3:
                    raise ReleaseError('Flatpak deployment expansion limit exceeded')
                with archive.extractfile(member) as stream:
                    data = stream.read()
                actual[member.name] = hashlib.sha256(data).hexdigest()
                regular_sizes[member.name] = member.size
                if re.search(r'\.so(?:\.\d+)*$', member.name):
                    binaries[member.name] = actual[member.name]
                if member.name == 'files/share/jms/JMS_BUILD_INFO.json':
                    built = json.loads(data)
                if member.name == 'metadata':
                    metadata = data.decode('utf-8')
                if path.name == 'libapp.so':
                    applications.append(record['buildId'].encode() in data)
            elif not member.isdir():
                raise ReleaseError('Unsupported Flatpak deployment member type')
    if actual != flatpak_application_members(expected, names):
        raise ReleaseError('Flatpak deployment member hashes differ from verified installation')
    for notice in FLATPAK_REQUIRED_LICENSES:
        name = 'files/share/licenses/' + notice
        if regular_sizes.get(name, 0) < 100:
            raise ReleaseError('Installed Flatpak corresponding license/notice is missing or incomplete: ' + notice)
    with zipfile.ZipFile(directory / flatpak['source']) as archive:
        source_license = hashlib.sha256(archive.read('JMS/LICENSE')).hexdigest()
    if actual['files/share/licenses/jms/LICENSE'] != source_license:
        raise ReleaseError('Installed Flatpak JMS license differs from complete committed source')
    if not binaries or binaries != record['nativeReview'].get('binaries'):
        raise ReleaseError('Flatpak native review differs from actual bundled libraries')
    if not isinstance(built, dict) or any(built.get(field) != record[field] for field in identity):
        raise ReleaseError('Installed Flatpak build identity differs from release')
    if applications != [True]:
        raise ReleaseError('Installed Flatpak AOT binary is not bound to the candidate build ID')
    parsed = configparser.ConfigParser(interpolation=None)
    if metadata:
        parsed.read_string(metadata)
    if ('Application' not in parsed or parsed['Application'].get('name') != 'com.jim608.jms'
            or parsed['Application'].get('runtime') != receipt['runtime']):
        raise ReleaseError('Installed Flatpak metadata has another application identity')
    return receipt


def validate_flatpak_inventory(directory, record):
    if (record.get('repository') != REPOSITORIES['linux'] or record.get('platform') != 'linux-x64'
            or record.get('sourceRepository') != 'jim608/JMS-Android'
            or not re.fullmatch(r'[a-f0-9]{40}', record.get('sourceCommit', ''))):
        raise ReleaseError('Flatpak shared source/repository identity mismatch')
    release_tag(record)
    expected_id = 'JMS-' + record['versionName'] + '-flatpak-' + record['sourceCommit'][:12]
    review = record.get('nativeReview', {})
    if (record.get('buildId') != expected_id or review.get('platform') != 'linux-x64'
            or review.get('missing') != [] or not review.get('materials')
            or any(record.get('validation', {}).get(field) is not True for field in ('install', 'launch'))):
        raise ReleaseError('Flatpak build identity, native materials or installed launch proof missing')
    files = prepared_assets(directory, record)
    flatpak = record['flatpak']
    required = {flatpak[field] for field in
                ('bundle', 'payload', 'receipt', 'buildManifest', 'nativeSources', 'source')}
    required.update(review['materials'])
    required.update(('RELEASE_NOTES.md', 'SHA256SUMS.txt'))
    if not required.issubset(files) or not flatpak['bundle'].endswith('.flatpak'):
        raise ReleaseError('Flatpak release asset inventory is incomplete')
    if ('update-linux.json' in files or any(name.endswith(('.pkg.tar.xz', '.pkg.tar.zst')) for name in files)
            or len([name for name in files if name.endswith('.flatpak')]) != 1):
        raise ReleaseError('Flatpak-only release must not supply pacman update metadata or packages')
    provenance = verify_flatpak_ci(record, files)
    verify_flatpak_payload(directory, record, files)
    native = json.loads((directory / flatpak['nativeSources']).read_text(encoding='utf-8'))
    if (not native.get('sources') or any(native.get('build', {}).get(field) != record[field]
            for field in ('platform', 'packageFormat', 'versionName', 'versionCode', 'sourceCommit', 'buildId'))
            or review.get('evidence') != flatpak['nativeSources']):
        raise ReleaseError('Flatpak native source evidence differs from the candidate')
    if len(review['materials']) != 1:
        raise ReleaseError('Flatpak exact corresponding source material archive required')
    with tarfile.open(directory / review['materials'][0], 'r:gz') as archive:
        if json.load(archive.extractfile('source-materials.json')) != native:
            raise ReleaseError('Flatpak native source archive differs from evidence manifest')
    privacy = scan_packages_cached([entry['path'] for entry in files.values()], load_policy(),
        ROOT / git('rev-parse', '--git-path', 'jms-privacy-cache'),
        flatpak_bindings={flatpak['bundle']: {
            'payloadPath': files[flatpak['payload']]['path'],
            'payloadSha256': files[flatpak['payload']]['sha256'],
            'provenanceSha256': provenance}})
    if not privacy.get('complete') or not privacy.get('accepted'):
        error = ReleaseError('Flatpak release asset privacy review required')
        # The scanner reports only paths, rule labels, hashes and completeness,
        # never matched values. Preserve it for the local caller without
        # changing rejection, printing it or adding it to public release assets.
        error.privacy_report = privacy
        raise error
    with zipfile.ZipFile(directory / flatpak['source']) as archive:
        version = re.search(rb'^version:\s*(\S+)', archive.read('JMS/pubspec.yaml'), re.M)
        if not version or version[1].decode() != record['versionName'] + '+' + str(record['versionCode']):
            raise ReleaseError('Flatpak complete source version differs from release')
        canonical = release_notes_from_archive(archive, record['versionName'])
    if (record.get('canonicalNotes') != canonical
            or record.get('canonicalNotesCommit') != record['sourceCommit']
            or (directory / 'RELEASE_NOTES.md').read_text(encoding='utf-8') != release_body_for_candidate(
                canonical, record['versionName'], record['sourceCommit'], record['buildId'])):
        raise ReleaseError('Flatpak release notes differ from canonical candidate source/identity')
    verify_source_archive(directory / flatpak['source'], record['sourceCommit'])
    checksums = (directory / 'SHA256SUMS.txt').read_text(encoding='ascii').splitlines()
    expected = {entry['sha256'] + '  ' + name for name, entry in files.items() if name != 'SHA256SUMS.txt'}
    if set(checksums) != expected or len(checksums) != len(expected):
        raise ReleaseError('Flatpak checksum inventory is incomplete or ambiguous')
    return record, files


def resume_publication_state(path, planned):
    if not path.exists():
        return planned
    saved = json.loads(path.read_text(encoding='utf-8'))
    if any(saved.get(field) != value for field, value in planned.items()):
        raise ReleaseError('Saved desktop publication identity differs; mutation refused')
    return saved


def publish_desktop(args):
    if not args.artifact_directory:
        raise ReleaseError('Desktop publication requires a prepared artifact directory')
    directory = Path(args.artifact_directory).resolve()
    record, files = (validate_web_inventory(directory) if args.platform == 'web'
                     else validate_inventory(directory, args.platform))
    if args.platform == 'linux' and record.get('packageFormat') == 'flatpak' and record['versionCode'] >= 84:
        expected = 'beta' if args.channel == 'prerelease' else 'stable'
        if flatpak_release_branch(directory, record) != expected:
            raise ReleaseError('Flatpak publication channel mismatch')
    if args.platform == 'windows' and args.channel == 'stable':
        if record.get('distribution') != 'installer-only':
            raise ReleaseError('Stable Windows release requires installer-only public assets')
        if record.get('releaseTag') != f'v{record["versionName"]}+{record["versionCode"]}':
            raise ReleaseError('Stable Windows tag must include the exact build version and code')
    tag = release_tag(record)
    require_standard_worktree(ROOT)
    require_standard_source(record['sourceCommit'], partial(git, strip=False))
    # The source SHA is a shared-source commit; the release tag belongs to the release repository.
    remote_source = git('ls-remote', 'https://github.com/jim608/JMS-Android.git', 'refs/heads/jms').split()[0]
    git('merge-base', '--is-ancestor', record['sourceCommit'], remote_source)
    checkout = ROOT / 'artifacts/release-repositories' / REPOSITORIES[args.platform].split('/')[1]
    if git('status', '--porcelain', cwd=checkout):
        raise ReleaseError('Release repository record must be committed before publication')
    release_commit = git('rev-parse', 'HEAD', cwd=checkout)
    if git('remote', 'get-url', 'origin', cwd=checkout).removesuffix('.git') != 'https://github.com/' + record['repository']:
        raise ReleaseError('Release repository checkout mismatch')
    expected = json.loads((checkout / 'releases' / (record['versionName'] + '.json')).read_text(encoding='utf-8'))
    if expected != record:
        raise ReleaseError('Committed release record differs from prepared inventory')
    notes = (directory / 'RELEASE_NOTES.md').read_text(encoding='utf-8').strip()
    if args.dry_run:
        print(json.dumps({'repository': record['repository'], 'sourceCommit': record['sourceCommit'],
                          'releaseCommit': release_commit, 'tag': tag, 'assets': len(files)}))
        return
    github = Github(repository=record['repository'])
    github.authenticate()
    existing = git('ls-remote', 'origin', 'refs/tags/' + tag, cwd=checkout)
    if existing and existing.split()[0] != release_commit:
        raise ReleaseError('Release tag exists at another commit; mutation refused')
    if not existing:
        subprocess.run(['git', 'push', '--atomic', 'origin', 'HEAD:refs/heads/jms',
                        'HEAD:refs/tags/' + tag], cwd=checkout, check=True)
    history = github.releases()
    releases = [item for item in history if item['tag_name'] == tag]
    if len(releases) > 1:
        raise ReleaseError('Ambiguous release tag')
    release = releases[0] if releases else github.api('repos/' + record['repository'] + '/releases', 'POST', {
        'tag_name': tag, 'target_commitish': release_commit, 'name': 'JMS ' + record['versionName'],
        'body': notes, 'draft': True, 'prerelease': args.channel == 'prerelease'})
    state = {'releaseId': release['id'], 'tag': tag, 'version': record['versionName'],
             'notes': notes, 'prerelease': args.channel == 'prerelease', 'sourceCommit': record['sourceCommit'],
             'releaseCommit': release_commit}
    state_path = directory / 'publication-state.json'
    state = resume_publication_state(state_path, state)
    verification = directory / 'verification'
    verification.mkdir(exist_ok=True)
    upload_complete_release(github, state, files,
        lambda: save_json(state_path, state), verification)
    public = github.api('repos/' + record['repository'] + '/releases/' + str(release['id']))
    anonymous = directory / 'anonymous-verification'
    anonymous.mkdir(exist_ok=True)
    for asset in public['assets']:
        expected = files[asset['name']]
        anonymous_download(asset['browser_download_url'], anonymous / asset['name'],
            expected['size'], expected['sha256'], repository=record['repository'])
    state['anonymousVerified'] = True
    save_json(state_path, state)
    print(public['html_url'])
