const path = require('node:path');
const { createRequire } = require('node:module');

async function main() {
    const [packageRoot, godot, project] = process.argv.slice(2);
    const fromPackage = createRequire(path.join(packageRoot, 'package.json'));
    const { Client } = fromPackage('@modelcontextprotocol/sdk/client/index.js');
    const { StdioClientTransport } = fromPackage('@modelcontextprotocol/sdk/client/stdio.js');
    const client = new Client({ name: 'atelier-agent', version: '1.0.0' }, { capabilities: {} });
    const transport = new StdioClientTransport({
        command: process.execPath,
        args: [path.join(packageRoot, 'build', 'index.js')],
        env: { ...process.env, GODOT_PATH: godot },
        stderr: 'ignore',
    });
    try {
        await client.connect(transport);
        const reply = await client.callTool({
            name: 'get_project_info',
            arguments: { projectPath: project },
        });
        const message = reply.content.filter(block => block.type === 'text').map(block => block.text).join('\n');
        if (reply.isError) throw new Error(message);
        process.stdout.write(message);
    } finally {
        await client.close();
    }
}

main().catch(error => {
    console.error(error.message);
    process.exitCode = 1;
});
