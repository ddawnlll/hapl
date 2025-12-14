Compiler Holy-APL language.

## Installation
### Dependencies
- ocaml compiler
- opam
- dune

### Unix-like operating systems 

#### Debian Linux 
```bash
sudo apt install opam
opam init
```

#### Arch Linux
```bash
sudo pacman -S dune caml
opam init
```

```bash
# Build and install Haplc
make
sudo make install
```
#### Windows
https://opam.ocaml.org/doc/Install.html#Windows
```bash
opam init 
opam install dune
dune build 
dune exec bin/main.exe
```

#### Zenith 
```
soon...
```
