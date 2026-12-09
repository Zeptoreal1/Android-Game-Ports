"""Prepare a local diagnostic checkout. Never alter the original QA7 fetch/driver."""
import hashlib, os, shutil, subprocess, sys
from pathlib import Path
TOOL=Path(__file__).resolve().parent
REL='6df60f2b221d9bc6bbec9f5b10870a84b4267bed0a6aeddb63c56c7cb127fae9'
def pin(path,sha):
    if hashlib.sha256(path.read_bytes()).hexdigest()!=sha:raise ValueError(f'pin mismatch: {path.name}')
def once(s,a,b):
    if s.count(a)!=1:raise ValueError('anchor changed: '+a)
    return s.replace(a,b,1)
def go(root,out):
    out.mkdir(exist_ok=False)
    build=root/'legacy-mobile/build-unlocked.sh'; ret=root/'legacy-mobile/qa7-retest'; dest=out/'legacy-mobile/build-unlocked.sh'
    pin(build,'22f739550d3a409e8e934cdf0634ccdc41747a4c5653aa124a4a40db050efdb2')
    pin(root/'legacy-android/touch.patch','9a11781dd8770985497a2758a64bcddad887beed457b39e5c41328382516073f')
    for name,sha in {'boot.sh':'70ba9bb222e46da396476b8f8fbf4a8082d7e09e7c8d5bd397e9b5ef2b28519b','driver.py':'7e068e0fb35f754011039ff7f7844df039989848096ed372533322703476a209','vision.py':'0109b2a1fa46076e854bbaae8b589f947455cd678a1815d3b538ddc6d284fe24','report.py':'732b7a505d2b47792edc156518afa0df43a72c459b03f918d8f5672f69570a09','test_offline.py':'d263b68f36bad2797c21e19e6d0b8c1fec90a6dd34459d619b6b6703de5dcd3e'}.items():pin(ret/name,sha)
    pin(TOOL/'splash.patch','04fdf57eed1b8f6a4f739b252fc888246ea02a3ba6a9f0e65e09d935c6333015')
    pin(TOOL/'settings.patch','f30cbe43d69ad8495212dc064e42690c9abc188fb3a0ee2be275c41a57fb5ce1')
    pin(TOOL/'cosmicube-unlock.py','65834c771189cd80c75fa843fc277c299c3e0041369b4d85ec55b3fa162bbc11')
    touch=TOOL/'touch-proof'
    pin(touch/'patch_touch.py','4ce680204fbf9f12c0e87e1fd42a7d0883dc692702664575f785fdaa63a29002')
    pin(touch/'touch_probe.py','5fb91b217791ecad051fb3c29ee867fca407d9ebd3a242da0d8dce9e59fdf05c')
    pin(touch/'candidate-driver.py','d1a1ecbc8f533023e49d5d163f4a2da02e5324e536541822f62b36f796ea5942')
    pin(touch/'candidate-report.py','c145fa6e843398274e4dab8ca4aa73b52fcedc12dd26368cd9c43fb697c6f125')
    dest.parent.mkdir();shutil.copyfile(build,dest)
    subprocess.run(['patch','--batch','--fuzz=0','-p1','-i',str(TOOL/'settings.patch')],cwd=out,check=True)
    a='git -C "$source" apply "$root/legacy-android/touch.patch"'
    b=a+'\n'+'''[[ "$(git -C "$source" hash-object source/Splash.hx)" == b2778ab7ad1fc91832b87589a555d8f61bcc659b ]]
git -C "$source" apply --check "$LEGACY_DIAG_TOOLS/splash.patch"
git -C "$source" apply "$LEGACY_DIAG_TOOLS/splash.patch"
[[ "$(git -C "$source" hash-object source/Splash.hx)" == 4f119e820734074268ea8b7df1031768ad63d2ee ]]
echo 'CANDIDATE SOURCE: Splash ownership experiment + Settings mobile right-arrow correction; NOT released QA7.' '''
    dest.write_text(once(dest.read_text(),a,b))
    compile_line="haxe \"$target/haxe/release.hxml\" -D android -D PLATFORM=android-28 -D HXCPP_ARM64 -D LEGACY_UNLOCKED_QA 2>&1 | tee \"$root/legacy-evidence/haxe.txt\""
    cmd='python3 -B "$LEGACY_DIAG_TOOLS/cosmicube-unlock.py" "$source"'
    touch_cmd='python3 -B "$LEGACY_DIAG_TOOLS/touch-proof/patch_touch.py" "$source"'
    dest.write_text(once(dest.read_text(),compile_line,'\n'.join((cmd,touch_cmd,compile_line))))
    candidate_qa=out/'qa7-retest'
    shutil.copytree(ret,candidate_qa)
    vision=TOOL/'candidate-vision.py'
    pin(vision,'c468e6f725c5bb0e4261b428ba8ed9402ee5386028f55b4bacc3b61df448ba30')
    shutil.copyfile(vision,candidate_qa/'vision.py')
    for src,dst in [('candidate-driver.py','driver.py'),('touch_probe.py','touch_probe.py'),('candidate-report.py','report.py')]:
        shutil.copyfile(touch/src,candidate_qa/dst)
    boot=(ret/'boot.sh').read_text()
    a='test "$(cat qa7-evidence/apk.sha256)" = '+REL
    boot=once(boot,a,'''[[ "${LEGACY_DIAG_SHA256:?}" =~ ^[a-f0-9]{64}$ ]]
[[ "$LEGACY_DIAG_SHA256" != "'''+REL+'''" && "$(cat qa7-evidence/apk.sha256)" == "$LEGACY_DIAG_SHA256" ]]
echo "CANDIDATE EMULATOR: run=$GITHUB_RUN_ID candidate_sha256=$LEGACY_DIAG_SHA256; released QA7 not tested."''')
    k='timeout 26m /usr/bin/python3 -B legacy-mobile/qa7-retest/driver.py'
    boot=once(boot,k,'''intro_rc=0
PYTHONPATH="$PWD/legacy-mobile/qa7-retest" timeout -k 15s 5m /usr/bin/python3 -B "$LEGACY_DIAG_TOOLS/intro_probe.py" || intro_rc=$?
mode_rc=0
timeout -k 15s 26m /usr/bin/python3 -B "$RUNNER_TEMP/legacy-candidate/qa7-retest/driver.py" || mode_rc=$?
printf 'Candidate diagnostic exit codes: intro=%s modes=%s\\n' "$intro_rc" "$mode_rc"
[[ "$intro_rc" == 0 && "$mode_rc" == 0 ]]''')
    (out/'boot-candidate.sh').write_text(boot)
    for sh in [dest,out/'boot-candidate.sh']:subprocess.run(['bash','-n',str(sh)],check=True)
if __name__=='__main__':go(Path.cwd(), Path(sys.argv[1]).resolve())
