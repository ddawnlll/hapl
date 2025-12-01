# Hapl Compiler Installation

This document outlines the steps to install the Hapl compiler. Choose between the binary installation for quick setup or manual build options for development or customization. Ensure your system meets basic requirements: a modern Unix-like OS (Linux, macOS) and Git for repository cloning.

## Binary Installation

For a straightforward installation, download the pre-built binary.

1. Fetch the latest release from the [official repository](https://codeberg.org/dawn_ll/haplc/releases).
2. Download the appropriate binary for your architecture (e.g., x86_64 Linux or macOS).
3. Make it executable: `chmod +x haplc`.
4. Move to a directory in your PATH: `sudo mv haplc /usr/local/bin/`.
5. Verify: `haplc --version`.

This method requires no compilation and is ideal for end-users.


## Manual build
If binaries are unavailable or you need to customize, build from source. First, clone the repository: 
```bash
git clone https://codeberg.org/dawn_ll/haplc
cd haplc
```
### Option 1: Using Docker

This is the simplest manual approach, leveraging Docker for a containerized build.

1. Install Docker from the [official site](https://www.docker.com/products/docker-desktop/) if not already present.
2. Build the Docker image: `docker build -t haplc .`.
3. Run the container to execute the compiler: 
```
docker run -it --rm -v $(pwd):/workspace haplc haplc yourfile.hapl
```
4. For development, mount volumes as needed to access built binaries.

Docker handles dependencies automatically, making it suitable for isolated environments.

### Option 2: Manual OCaml Build

Build natively using OCaml and Dune. This requires more setup but allows direct integration.

#### Install OCaml and Dune

1. Install OCaml via OPAM (recommended package manager):
   - On Linux/macOS: `sh <(curl -fsSL https://raw.github.com/ocaml/opam/master/shell/install.sh)`.
   - Initialize: `opam init`.
   - Update and install: `opam update && opam install ocaml dune`.
2. Verify: `ocaml --version` and `dune --version`.

Alternatively, use system package managers: `apt install ocaml dune` on Debian-based systems or `brew install ocaml dune` on macOS.

#### Build and Run

1. Ensure you're in the cloned repository directory.
2. Build the project: `dune build`.
3. Execute the binary: `dune exec ./bin/main.exe` (or `./_build/default/bin/main.exe` directly).
4. To compile a Hapl file: `./_build/default/bin/main.exe yourfile.hapl`.

The built executable is in `_build/default/bin/`. Add it to your PATH for convenience. If issues arise, check dependencies like OPAM packages specified in the project's `opam` file.