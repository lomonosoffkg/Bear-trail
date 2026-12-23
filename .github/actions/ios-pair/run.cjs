const {spawnSync} = require('node:child_process');
const result = spawnSync('python3', ['-u', 'tool/paired_drive.py', 'ios'], {stdio: 'inherit'});
process.exitCode = result.status ?? 1;
