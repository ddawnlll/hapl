import * as vscode from "vscode";
import {
  LanguageClient,
  LanguageClientOptions,
  ServerOptions,
  TransportKind,
} from "vscode-languageclient/node";

let client: LanguageClient | undefined;

export function activate(context: vscode.ExtensionContext): void {
  const config = vscode.workspace.getConfiguration("hapl");
  const serverPath = config.get<string>("serverPath", "haplc");

  const serverOptions: ServerOptions = {
    command: serverPath,
    args: ["lsp"],
    transport: TransportKind.stdio,
  };

  const clientOptions: LanguageClientOptions = {
    documentSelector: [{ scheme: "file", language: "hapl" }],
    synchronize: {
      fileEvents: vscode.workspace.createFileSystemWatcher("**/*.hapl"),
    },
  };

  client = new LanguageClient(
    "haplc",
    "HAPL Language Server (haplc lsp)",
    serverOptions,
    clientOptions,
  );

  // Resolve workspace-relative server paths at activation time.
  const resolved = serverPath.startsWith(".")
    ? vscode.Uri.joinPath(
        vscode.workspace.workspaceFolders?.[0]?.uri ??
          vscode.Uri.file(process.cwd()),
        serverPath,
      ).fsPath
    : serverPath;
  if (resolved !== serverPath) {
    client = new LanguageClient(
      "haplc",
      "HAPL Language Server (haplc lsp)",
      { command: resolved, args: ["lsp"], transport: TransportKind.stdio },
      clientOptions,
    );
  }

  void client.start();
}

export function deactivate(): Thenable<void> | undefined {
  return client?.stop();
}
