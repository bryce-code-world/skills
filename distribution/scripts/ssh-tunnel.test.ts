import { test, expect } from 'bun:test';
import { spawn, type ChildProcess } from 'node:child_process';
import net from 'node:net';
import { withSshTunnel } from './ssh-tunnel.ts';

test('owned tunnel closes after success or operation failure; separate calls get separate ports', async () => {
  const children: ChildProcess[] = [], ports: string[] = [];
  const launch = (args: string[]) => {
    expect(args).toContain('BatchMode=yes');
    expect(args).toContain('StrictHostKeyChecking=yes');
    expect(args).toContain('ExitOnForwardFailure=yes');
    for (const option of ['IgnoreUnknown=ForkAfterAuthentication', 'ForkAfterAuthentication=no', 'ControlMaster=no', 'ControlPath=none', 'ControlPersist=no', 'ClearAllForwardings=yes']) expect(args).toContain(option);
    expect(args[args.indexOf('-W') + 1]).toBe('127.0.0.1:8873');
    const child = spawn(process.execPath, ['-e', 'process.stdin.pipe(process.stdout)'], { stdio: ['pipe', 'pipe', 'ignore'], windowsHide: true });
    children.push(child); return child;
  };
  const operation = async (base: string, fail = false) => {
    const port = new URL(base).port; ports.push(port);
    const contender = net.createServer();
    const occupied = await new Promise<boolean>(resolve => {
      contender.once('error', (error: any) => resolve(error.code === 'EADDRINUSE'));
      contender.listen(Number(port), '127.0.0.1', () => resolve(false));
    });
    if (contender.listening) await new Promise<void>(resolve => contender.close(() => resolve()));
    expect(occupied).toBe(true);
    await new Promise<void>((resolve, reject) => {
      const socket = net.createConnection({ host: '127.0.0.1', port: Number(port) }, () => socket.write('echo'));
      socket.once('data', data => { expect(data.toString()).toBe('echo'); resolve(); });
      socket.once('error', reject);
      // Leave this socket open so cleanup must handle keep-alive connections.
    });
    if (fail) throw new Error('operation-failed');
    return 'ok';
  };
  const results = await Promise.all([
    withSshTunnel({ host: 'test-host' }, base => operation(base), launch),
    withSshTunnel({ host: 'test-host' }, base => operation(base, true), launch).catch(error => error.message),
  ]);
  expect(results).toEqual(['ok', 'operation-failed']);
  expect(new Set(ports).size).toBe(2);
  for (const child of children) expect(child.exitCode !== null || child.signalCode !== null).toBe(true);
  for (const port of ports) {
    const closed = await new Promise<boolean>(resolve => {
      const socket = net.createConnection({ host: '127.0.0.1', port: Number(port) });
      socket.once('error', () => { socket.destroy(); resolve(true); });
      socket.once('connect', () => { socket.destroy(); resolve(false); });
    });
    expect(closed).toBe(true);
  }
}, 30000);

test('SSH stream failure closes the connection and invalid configuration never spawns', async () => {
  let called = false, launched = false;
  const launch = () => { launched = true; return spawn(process.execPath, ['-e', 'process.exit(1)'], { stdio: 'ignore', windowsHide: true }); };
  await expect(withSshTunnel({ host: '-oProxyCommand=bad' }, async () => { called = true; }, launch)).rejects.toThrow('Invalid SSH');
  expect(launched).toBe(false);
  await expect(withSshTunnel({ host: 'test-host', remotePort: 0 }, async () => {}, launch)).rejects.toThrow('Invalid SSH');
  const result = await withSshTunnel({ host: 'test-host' }, base => new Promise<string>(resolve => {
    const socket = net.createConnection({ host: '127.0.0.1', port: Number(new URL(base).port) }, () => socket.write('request'));
    socket.once('data', () => { called = true; });
    socket.once('close', () => resolve('closed'));
    socket.once('error', () => socket.destroy());
  }), launch);
  expect(result).toBe('closed');
  expect(called).toBe(false);
}, 30000);
