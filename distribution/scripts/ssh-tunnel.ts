import net from 'node:net';
import { spawn, type ChildProcess } from 'node:child_process';

export async function withSshTunnel<T>(
  config: { host: string; remotePort?: number },
  operation: (baseURL: string) => Promise<T>,
  launch: (args: string[]) => ChildProcess = args => spawn('ssh', args, { stdio: ['pipe', 'pipe', 'ignore'], windowsHide: true }),
): Promise<T> {
  const remotePort = config.remotePort ?? 8873;
  if (typeof config.host !== 'string' || !/^[a-zA-Z0-9][a-zA-Z0-9._-]*$/.test(config.host) || !Number.isInteger(remotePort) || remotePort < 1 || remotePort > 65535) throw new Error('Invalid SSH host alias or service port');
  type Owned = { child: ChildProcess; closed: boolean; finished: Promise<void> };
  const children = new Set<Owned>(), sockets = new Set<net.Socket>();
  let closing = false;
  const terminate = (entry: Owned, signal: NodeJS.Signals = 'SIGTERM') => {
    if (!entry.closed && entry.child.exitCode === null && entry.child.signalCode === null) entry.child.kill(signal);
  };
  const waitForExit = async (entry: Owned) => {
    let timer: ReturnType<typeof setTimeout> | undefined;
    try { await Promise.race([entry.finished, new Promise<void>(resolve => { timer = setTimeout(resolve, 2000); })]); }
    finally { clearTimeout(timer); }
  };
  // Hold the listener for its entire lifetime; never hand a released port to SSH.
  const server = net.createServer(socket => {
    // A draft job is sequential; bound local fan-out and idle connections.
    if (closing || sockets.size >= 4 || children.size >= 4) { socket.destroy(); return; }
    sockets.add(socket);
    let child: ChildProcess;
    try {
      child = launch(['-T', '-o', 'BatchMode=yes', '-o', 'StrictHostKeyChecking=yes',
        '-o', 'IgnoreUnknown=ForkAfterAuthentication',
        '-o', 'ForkAfterAuthentication=no', '-o', 'ControlMaster=no', '-o', 'ControlPath=none',
        '-o', 'ControlPersist=no', '-o', 'ClearAllForwardings=yes', '-o', 'PermitLocalCommand=no',
        '-o', 'ExitOnForwardFailure=yes', '-o', 'ConnectTimeout=10', '-o', 'ServerAliveInterval=30',
        '-W', `127.0.0.1:${remotePort}`, config.host]);
    } catch { sockets.delete(socket); socket.destroy(); return; }
    const entry: Owned = { child, closed: false, finished: Promise.resolve() };
    entry.finished = new Promise<void>(resolve => child.once('close', () => {
      entry.closed = true; children.delete(entry); socket.destroy(); resolve();
    }));
    children.add(entry);
    child.once('error', () => socket.destroy());
    child.stdin?.on('error', () => socket.destroy());
    child.stdout?.on('error', () => socket.destroy());
    socket.on('error', () => terminate(entry));
    socket.once('close', () => { sockets.delete(socket); terminate(entry); });
    socket.setTimeout(190000, () => socket.destroy());
    if (!child.stdin || !child.stdout) { socket.destroy(); return; }
    socket.pipe(child.stdin); child.stdout.pipe(socket);
  });
  await new Promise<void>((resolve, reject) => {
    server.once('error', reject); server.listen(0, '127.0.0.1', resolve);
  });
  try {
    const address = server.address();
    if (!address || typeof address === 'string') throw new Error('Cannot allocate a local tunnel port');
    return await operation(`http://127.0.0.1:${address.port}`);
  } finally {
    closing = true;
    const owned = [...children];
    for (const socket of sockets) socket.destroy();
    const listenerClosed = new Promise<void>((resolve, reject) => server.close(error => error ? reject(error) : resolve()));
    await Promise.all(owned.map(async entry => {
      terminate(entry); await waitForExit(entry);
      if (!entry.closed) { terminate(entry, 'SIGKILL'); await waitForExit(entry); }
      if (!entry.closed) throw new Error('Owned SSH process did not exit; cleanup incomplete');
    }));
    await listenerClosed;
  }
}
