"""Offline candidate-only contracts. Not an Android game run."""
import hashlib, importlib.util, os, subprocess, sys, tempfile, unittest
from pathlib import Path
HERE=Path(__file__).resolve().parent
ROOT=Path.cwd();sys.path.insert(0,str(ROOT/'legacy-mobile/qa7-retest'));sys.path.insert(0,str(HERE))
import intro_probe as i,prepare
L='I/trace   ( 4971): source/Splash.hx:42: LegacyIntroVideo:'
N=['load:true','play:true','opening','format','end','dispose-begin:ended-or-start-failed','dispose-end:ended-or-start-failed','finish']
S=['load:true','play:true','opening','format','finish','dispose-begin:skip-or-finish','dispose-end:skip-or-finish']
PKG='io.vsimpostor.legacy.qa.unlocked'
class Check(unittest.TestCase):
 def test_pid_log(self):
    self.assertEqual(i.video_events('\n'.join([L+'opening',L.replace('4971','5286')+'end','echo '+L+'end',L+'end extra']),'4971'),['opening'])
 def test_two_paths(self):
    self.assertTrue(i.path_ok(N,'natural'));self.assertTrue(i.path_ok(S,'skip'))
    self.assertFalse(i.path_ok(N,'skip'));self.assertFalse(i.path_ok(S,'natural'))
 def test_start_failure_and_wrong_order(self):
    for v in (N[1:],N+['load:false'],N+['play:false'],N[:4]+[N[6],N[5],N[7]],N+['dispose-end:state-destroy'],S+['end']):
        self.assertFalse(i.path_ok(v,'skip' if v==S+['end'] else 'natural'))
 def test_no_video_started_no_pass(self):
    self.assertFalse(i.path_ok([x for x in S if x not in ('opening','format')],'skip'))
    self.assertFalse(i.path_ok([x for x in N if x not in ('opening','format')]+['opening'],'natural'))
 def test_foreground(self):
    a='  mResumedActivity: ActivityRecord{abc u0 '+PKG+'/.MainActivity t23}'
    x='  topResumedActivity=ActivityRecord{xyz u0 com.android.launcher/.Launcher t1}'
    self.assertTrue(i.front(a,PKG));self.assertFalse(i.front(a+'\n'+x,PKG));self.assertFalse(i.front('',PKG))
 def test_prep_and_candidate_sha_gate(self):
    with tempfile.TemporaryDirectory() as td:
        temp=Path(td);out=temp/'out';prepare.go(ROOT,out)
        old=(ROOT/'legacy-mobile/qa7-retest/boot.sh').read_text()
        b=(out/'boot-candidate.sh').read_text();self.assertIn('= '+prepare.REL,old)
        self.assertIn('installed-base.txt',b);self.assertIn("sha256sum -c -",b)
        self.assertNotIn(r'\${LEGACY_DIAG_SHA256',b)
        generated=(out/'legacy-mobile/build-unlocked.sh').read_text()
        self.assertLess(generated.index('apply "$root/legacy-android/touch.patch"'),generated.index('apply "$LEGACY_DIAG_TOOLS/splash.patch"'))
        self.assertIn('var tappedArrow:AddBox',generated)
        preamble=b.split('\ncleanup()')[0]
        (temp/'probe.apk').write_bytes(b'synthetic, never an APK'); good=hashlib.sha256((temp/'probe.apk').read_bytes()).hexdigest()
        (temp/'qa7-evidence').mkdir(); env=dict(os.environ,GITHUB_ACTIONS='true',GITHUB_REPOSITORY='Zeptoreal1/Android-Game-Ports',GITHUB_REF='refs/heads/impostor-legacy-android',ANDROID_HOME='/unused',GITHUB_RUN_ID='synthetic',APK=str(temp/'probe.apk'))
        for disp,candidate,ok in ((good,good,True),(prepare.REL,prepare.REL,False),(good,'',False),(good,'1'*64,False),('2'*64,'2'*64,False)):
            (temp/'qa7-evidence/apk.sha256').write_text(disp+'\n')
            ret=subprocess.run(['bash','-c',preamble],cwd=temp,env=dict(env,LEGACY_DIAG_SHA256=candidate),capture_output=True)
            self.assertEqual(ret.returncode==0,ok,ret.stderr)
if __name__=='__main__':unittest.main()
