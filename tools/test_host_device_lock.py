import os, pathlib, subprocess, sys, tempfile, unittest
from host_device_lock import HostDeviceLock
class DeviceLockTests(unittest.TestCase):
 def test_real_other_process_rejected_then_owner_exit_releases(self):
  with tempfile.TemporaryDirectory() as d:
   script="from host_device_lock import HostDeviceLock; import sys; l=HostDeviceLock('ios','device-1','child',sys.argv[1]); l.acquire(); print('locked',flush=True); sys.stdin.read()"
   p=subprocess.Popen([sys.executable,'-c',script,d],stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True,env={**os.environ,'PYTHONPATH':str(pathlib.Path(sys.modules[HostDeviceLock.__module__].__file__).parent)})
   try:
    self.assertEqual(p.stdout.readline().strip(),'locked')
    with self.assertRaises(OSError):HostDeviceLock('ios','device-1','parent',d).acquire()
    with HostDeviceLock('ios','device-2','other',d):pass
    p.kill();p.wait(timeout=5)
    with HostDeviceLock('ios','device-1','new',d):pass
   finally:
    if p.poll() is None:p.kill();p.wait()
    p.stdin.close();p.stdout.close()
 def test_lock_inode_is_not_unlinked_and_symlink_root_is_rejected(self):
  with tempfile.TemporaryDirectory() as d:
   root=pathlib.Path(d)/'locks'
   with HostDeviceLock('android','serial','run',root) as l:path=l.path;ino=path.stat().st_ino
   self.assertTrue(path.exists())
   with HostDeviceLock('android','serial','next',root):self.assertEqual(path.stat().st_ino,ino)
   link=pathlib.Path(d)/'link';link.symlink_to(root,target_is_directory=True)
   with self.assertRaises(OSError):HostDeviceLock('ios','d','r',link).acquire()
 def test_lock_survives_parent_release_while_detached_workload_is_alive(self):
  with tempfile.TemporaryDirectory() as d:
   lock=HostDeviceLock('ios','d','owner',d).acquire()
   child=subprocess.Popen([sys.executable,'-c',"import time; print('ready',flush=True); time.sleep(30)"],stdout=subprocess.PIPE,text=True,start_new_session=True,pass_fds=lock.inherited_fds)
   try:
    self.assertEqual(child.stdout.readline().strip(),'ready');lock.release()
    with self.assertRaises(OSError):HostDeviceLock('ios','d','competitor',d).acquire()
    child.kill();child.wait(timeout=5)
    with HostDeviceLock('ios','d','next',d):pass
   finally:
    lock.release()
    if child.poll() is None:child.kill();child.wait()
    child.stdout.close()
 def test_default_namespace_ignores_process_tmpdir(self):
  from unittest.mock import patch
  with patch.dict(os.environ,{'TMPDIR':'/different/checkout/tmp'}):
   self.assertEqual(HostDeviceLock('ios','d','a').root, pathlib.Path('/tmp').resolve()/('fastbot-device-locks-'+str(os.getuid())))
