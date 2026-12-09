<p align="center">
  <img src="static/banner.svg" alt="dejavu" width="820">
</p>

<p align="center">My personal Fedora Server + dwl (Wayland) install script.</p>

dejavu turns a fresh Fedora Server install into my usual setup: my packages, my
build of [dwl](https://github.com/0m-km/dwl) with foot and wmenu, my dotfiles.
The old Arch Linux + Xorg/dwm version lives on the
[`arch`](https://github.com/0m-km/dejavu/tree/arch) branch.

```bash
./dejavu.sh                     # uses static/progs.csv
./dejavu.sh path/to/progs.csv   # uses another package list
```

Run it as your normal user, not root; it asks for your sudo password once and
keeps it alive while it runs. Log in on tty1 afterwards to start dwl.

## Credits

Made by Omar Gmar ([@me0mar](https://github.com/me0mar)). Inspired by
[Luke Smith](https://github.com/LukeSmithxyz) and his
[LARBS](https://github.com/LukeSmithxyz/LARBS) script.
