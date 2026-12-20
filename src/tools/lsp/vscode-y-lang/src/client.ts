// Locate ycc and build the arguments for the extension's stdio transport.
import * as vscode from 'vscode';
import * as path from 'path';
import * as fs from 'fs';

/** Where ycc might be, in the order we look. Each is tried in turn. */
export interface SearchSpec {
    /** `y.lsp.serverPath`, if set. If this is wrong we do not search: an
     *  explicit setting that does not work is a configuration error, and
     *  silently falling back to a different binary would be baffling. */
    configured: string | undefined;
    /** This extension's own directory. */
    extensionDir: string;
    /** The workspace folder, for the repo layout where `make ycc` puts the
     *  binary at the root. */
    workspaceRoot: string | undefined;
}

/** One place we looked. The path is enough: findServer filters by stat, so
 *  there is no "why" to report -- anything that is not runnable is simply not
 *  there as far as the search is concerned, and notFoundMessage lists them all. */
interface Probe {
    path: string;
}

function isExecutableFile(p: string): boolean {
    try {
        const st = fs.statSync(p);
        if (!st.isFile()) {
            return false;
        }
        fs.accessSync(p, fs.constants.X_OK);
        return true;
    } catch {
        return false;
    }
}

/**
 * The candidate paths, in order, with the ones that are not runnable filtered
 * out. Exported so a test can check the ORDER without spawning anything: the
 * order is the part with a judgement in it.
 */
export function candidates(spec: SearchSpec): Probe[] {
    const names = process.platform === 'win32' ? ['ycc.exe'] : ['ycc'];
    const out: Probe[] = [];

    if (spec.configured && spec.configured.length > 0) {
        out.push({ path: spec.configured });
        return out;
    }
    for (const n of names) {
        out.push({ path: path.join(spec.extensionDir, n) });
        if (spec.workspaceRoot && vscode.workspace.isTrusted) {
            out.push({ path: path.join(spec.workspaceRoot, n) });
        }
        for (const dir of (process.env.PATH ?? '').split(path.delimiter)) {
            if (path.isAbsolute(dir)) out.push({ path: path.join(dir, n) });
        }
    }
    return out;
}

export function findServer(spec: SearchSpec): string | undefined {
    for (const c of candidates(spec)) {
        if (isExecutableFile(c.path)) {
            return c.path;
        }
    }
    return undefined;
}

/** What to tell the user when no ycc could be found. */
export function notFoundMessage(spec: SearchSpec): string {
    if (spec.configured && spec.configured.length > 0) {
        return (
            `y.lsp.serverPath is set to '${spec.configured}', which is not an executable file. ` +
            `Fix the setting, or clear it to search automatically.`
        );
    }
    const tried = candidates(spec)
        .map((c) => c.path)
        .join('\n  ');
    return (
        `Could not find the ycc binary. Build it with 'make ycc' at the repository root, ` +
        `or set y.lsp.serverPath to its location.\nLooked in:\n  ${tried}`
    );
}

export function serverArgs(root: string | undefined, warnings?: boolean): string[] {
    const args: string[] = ['lsp'];
    if (root && root.length > 0) {
        args.push('--root', root);
    }
    if (warnings === true) {
        args.push('-W');
    }
    return args;
}

export function config(): {
    serverPath: string | undefined;
    rootPath: string | undefined;
    checkOnChange: boolean;
    warnings: boolean;
    trace: 'off' | 'messages' | 'verbose';
    timing: boolean;
} {
    const cfg = vscode.workspace.getConfiguration('y.lsp');
    return {
        serverPath: cfg.get<string>('serverPath') || undefined,
        rootPath: cfg.get<string>('rootPath') || undefined,
        // R1.6. `false` is `ycc`'s own default, so this is today's behaviour
        // spelled out rather than a new default -- see serverArgs for why.
        warnings: cfg.get<boolean>('warnings', false),
        // Default ON, and the default is spelled out rather than left to
        // `get<boolean>`'s own: a client that sends nothing must get the
        // behaviour the server has always had. The server reads it as
        // `initializationOptions.checkOnChange` and treats anything that is not a
        // bool as ON, so the two defaults cannot drift apart silently.
        checkOnChange: cfg.get<boolean>('checkOnChange', true),
        // ON by default, and spelled out rather than left to get<boolean>'s own:
        // these lines are how a person tells whether the server or the editor is
        // the slow side, so the default has to be the useful one. It was off by
        // default once and that was wrong -- turning a requested diagnostic off
        // because it might be costing something is a guess wearing a fix.
        timing: cfg.get<boolean>('timing', true),
        trace: cfg.get<'off' | 'messages' | 'verbose'>('trace.server', 'off'),
    };
}

/** The workspace root: the setting if given, else the first folder. */
export function workspaceRoot(): string | undefined {
    const cfg = config();
    if (cfg.rootPath && cfg.rootPath.length > 0) {
        return path.resolve(cfg.rootPath);
    }
    const folders = vscode.workspace.workspaceFolders;
    if (folders && folders.length > 0) {
        return folders[0].uri.fsPath;
    }
    return undefined;
}
