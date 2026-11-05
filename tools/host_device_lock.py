"""Same-host, same-user device exclusion shared by all cooperating checkouts.

Lock files are persistent: unlinking would allow two locked inodes for one device.
Kernel flock releases automatically when the owning process dies. This is not a
claim against unrelated raw adb/XCTest sessions or a second host (Android also
retains its existing device-side transaction lock).
"""
import fcntl
import hashlib
import json
import os
from pathlib import Path
import stat
import tempfile

class HostDeviceLock:
    def __init__(self, platform, device, run_id, root=None):
        if platform not in ('android','ios') or not isinstance(device,str) or not device:
            raise ValueError('explicit platform/device identity required')
        self.root=Path(root) if root is not None else Path('/tmp').resolve()/('fastbot-device-locks-'+str(os.getuid()))
        self.path=self.root/(hashlib.sha256((platform+':'+device).encode()).hexdigest()+'.lock')
        self.platform,self.device,self.run_id=platform,device,run_id
        self.fd=None
    def acquire(self):
        if self.fd is not None:raise OSError('device lock already acquired')
        self.root.mkdir(mode=0o700,parents=True,exist_ok=True)
        info=self.root.lstat()
        if not stat.S_ISDIR(info.st_mode) or info.st_uid!=os.getuid() or info.st_mode & 0o077:
            raise OSError('device lock directory must be private, owned and not a symlink')
        directory=os.open(str(self.root),os.O_RDONLY|os.O_DIRECTORY|os.O_NOFOLLOW)
        fd=None
        try:
            opened=os.fstat(directory)
            if (opened.st_dev,opened.st_ino)!=(info.st_dev,info.st_ino):raise OSError('device lock directory changed')
            fd=os.open(self.path.name,os.O_RDWR|os.O_CREAT|os.O_NOFOLLOW,0o600,dir_fd=directory)
            info=os.fstat(fd)
            if not stat.S_ISREG(info.st_mode) or info.st_uid!=os.getuid() or info.st_nlink!=1 or info.st_mode & 0o077:
                raise OSError('invalid device lock file')
            try:fcntl.flock(fd,fcntl.LOCK_EX|fcntl.LOCK_NB)
            except BlockingIOError:raise OSError('device already owned by another cooperating Fastbot session')
            owner=json.dumps(dict(platform=self.platform,device=self.device,run_id=self.run_id,pid=os.getpid())).encode()
            os.ftruncate(fd,0);os.write(fd,owner);os.fsync(fd)
            self.fd=fd;fd=None
            return self
        finally:
            if fd is not None:os.close(fd)
            os.close(directory)
    @property
    def inherited_fds(self):return (self.fd,) if self.fd is not None else ()
    def release(self):
        if self.fd is not None:
            fd,self.fd=self.fd,None
            os.close(fd)
    def __enter__(self):return self.acquire()
    def __exit__(self,*args):self.release()


def inherited_device_fds(environment):
    """Forward the owned lock only to automation children, not log collectors."""
    value=environment.get('FASTBOT_DEVICE_LOCK_FD')
    if value is None:return ()
    if not isinstance(value,str) or not value.isdigit() or int(value)<=2:raise OSError('invalid device lock descriptor')
    fd=int(value);info=os.fstat(fd)
    if not stat.S_ISREG(info.st_mode) or info.st_uid!=os.getuid() or info.st_nlink!=1 or info.st_mode & 0o077:raise OSError('invalid inherited device lock')
    return (fd,)
