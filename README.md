# tp-arm64-busybox — Linux embarqué ARM64

Distribution Linux minimale pour **ARM64 (aarch64)**, construite *from scratch* (sans Buildroot ni Yocto) à partir des sources officielles : noyau Linux, BusyBox et PHP. Elle est validée dans **QEMU**, puis portée sur **Raspberry Pi**.

Le rapport technique est dans [`RAPPORT.md`](RAPPORT.md) ; les captures d'écran dans [`docs/captures/`](docs/captures/).

## Environnement de build

| Élément | Choix |
|---|---|
| Machine de build | VM Debian 13 (x86_64) sous VMware, 4 vCPU / 3 Go RAM |
| Compilateur croisé | `gcc-aarch64-linux-gnu` 14.2 (paquet Debian, version figée par apt) |
| Noyau | Linux 6.12 (LTS) — kernel.org |
| BusyBox | 1.36.1 — busybox.net |
| PHP | 8.4.25 (`php-cgi`) — php.net |
| Noyau Raspberry Pi | branche `rpi-6.12.y` — github.com/raspberrypi/linux |
| Émulateur | QEMU 10 (`qemu-system-aarch64`, machines `virt` et `raspi3b`) |

Les versions sont centralisées dans `scripts/env.sh`. Les archives sont vérifiées par **SHA-256** et les fichiers `.config` sont sauvegardés dans `configs/` : relancer les scripts reproduit exactement le même système.

## Arborescence du dépôt

```
scripts/
  env.sh              variables communes (versions, chemins, toolchain)
  00-install-deps.sh  installe la toolchain croisée, QEMU et les outils
  01-kernel.sh        noyau mainline arm64 (QEMU virt) -> out/Image
  02-busybox.sh       BusyBox statique
  02b-php.sh          php-cgi statique
  03-rootfs.sh        arborescence de la cible (rootfs/) : BusyBox + PHP + site
  04-initramfs.sh     génère out/initramfs.cpio.gz
  05-qemu.sh          démarre la cible dans QEMU (machine virt, VirtIO)
  06-rpi-kernel.sh    noyau officiel Raspberry Pi + Device Trees -> out/rpi/
  07-sdcard.sh        image de carte SD -> out/rpi/sdcard.img
  08-qemu-rpi.sh      démarre la cible dans QEMU (Raspberry Pi 3B)
files/
  init                script de démarrage (PID 1)
  overlay/            fichiers copiés tels quels dans le rootfs (httpd.conf, php.ini, site, DHCP)
  rpi/                config.txt et cmdline.txt de la partition de boot du Pi
configs/              configurations noyau/BusyBox/PHP, commit du noyau Pi, empreintes du firmware
docs/captures/        captures d'écran des tests
```

`dl/`, `build/`, `rootfs/` et `out/` sont générés et exclus du dépôt (`.gitignore`).

## Utilisation

```bash
./scripts/00-install-deps.sh
./scripts/01-kernel.sh      # ~1 h sur 4 cœurs
./scripts/02-busybox.sh
./scripts/02b-php.sh        # ~3 min
./scripts/03-rootfs.sh
./scripts/04-initramfs.sh
./scripts/05-qemu.sh        # QEMU virt ; page web sur http://<IP de la VM>:8080/
# Raspberry Pi
./scripts/06-rpi-kernel.sh  # ~1 h
./scripts/07-sdcard.sh
./scripts/08-qemu-rpi.sh    # Pi 3B émulé ; quitter QEMU : Ctrl-A puis X
```

## Séquence de démarrage

```
QEMU (firmware virt)
  └─> charge le noyau out/Image + l'initramfs en RAM
        └─> noyau Linux arm64
              ├─ initialise CPU, mémoire, console série PL011 (ttyAMA0)
              ├─ décompresse initramfs.cpio.gz dans un rootfs en RAM
              ├─ ouvre /dev/console (créé dans l'archive)
              └─> exécute /init (rdinit=/init) = PID 1
                    ├─ monte /proc, /sys, /dev (devtmpfs), /dev/pts
                    ├─ monte /tmp et /run en tmpfs (nosuid, nodev)
                    ├─ hostname, journal de boot -> /var/log/boot.log
                    └─> boucle : shell BusyBox sur la console série
```

1. **QEMU** simule une carte ARM64 générique (`-M virt`) et place en mémoire le noyau (`-kernel`) et l'initramfs (`-initrd`). La ligne de commande noyau `console=ttyAMA0 rdinit=/init` indique la console série et le programme à lancer.
2. **Le noyau** démarre, détecte le matériel virtuel (UART PL011, périphériques VirtIO) puis décompresse l'archive `cpio` en un système de fichiers en RAM (`rootfs`).
3. **`/init`** est le premier processus (PID 1). Il monte les systèmes de fichiers virtuels, puis lance un shell BusyBox via `setsid cttyhack` pour avoir un vrai terminal de contrôle (Ctrl-C fonctionnel).
4. **PID 1 ne doit jamais se terminer** : sinon, le noyau déclenche un *Kernel Panic* (« Attempted to kill init »). Le shell est donc relancé en boucle si l'utilisateur tape `exit`.

## Choix techniques et sécurité

- **Noyau sans modules** (`CONFIG_MODULES=n`) : tout est intégré à l'image. Il n'y a pas de `/lib/modules` sur la cible et il est impossible de charger un module malveillant à chaud.
- **BusyBox statique et strippée** : aucune dépendance à une bibliothèque partagée (pas de `LD_PRELOAD` ni de détournement de libc possible). Un seul binaire d'environ 2 Mo fournit toutes les commandes.
- **Pas de gestionnaire de paquets sur la cible** : le système est figé à la compilation, ce qui réduit la surface d'attaque et rend toute modification visible.
- **`/tmp` et `/run` en `nosuid,nodev`** : un fichier déposé ne peut ni obtenir des droits root, ni servir de faux périphérique.
- **Archive initramfs construite avec `fakeroot`** : les fichiers appartiennent à `root:root` sans exécuter le build en root.
- **Intégrité des sources** : vérification SHA-256 des archives noyau et BusyBox avant compilation.

## Diagnostic

| Symptôme | Cause probable |
|---|---|
| `Kernel panic - not syncing: No working init found` | `/init` absent, non exécutable ou avec des fins de ligne CRLF |
| `Kernel panic ... Attempted to kill init` | le script `/init` s'est terminé |
| `unable to open an initial console` | `/dev/console` absent de l'initramfs |
| Aucun affichage | mauvaise console (`console=ttyAMA0` requis sur `virt` ; sur Pi 3 voir l'incident de la semaine 3) |

Le journal de boot est consultable sur la cible : `cat /var/log/boot.log`.

## Semaine 1 — Captures

Noyau mainline compilé (67 min) et BusyBox vérifiée **statique et strippée** :

![Compilation du noyau](docs/captures/s1-01-noyau-compile.png)
![BusyBox statique](docs/captures/s1-02-busybox-statique.png)

Démarrage dans QEMU jusqu'au shell, sans Kernel Panic (CPU `0xd03` = Cortex-A53) :

![Boot QEMU](docs/captures/s1-03-boot-qemu.png)

Arborescence minimale, systèmes de fichiers montés par `/init` (`/tmp` et `/run` en `nosuid,nodev`) :

![Arborescence](docs/captures/s1-04-arborescence.png)
![Montages](docs/captures/s1-05-montages.png)

Journal de boot conservé dans `/var/log/boot.log`, et shell relancé après `exit` (PID 1 ne meurt jamais) :

![boot.log et relance du shell](docs/captures/s1-06-bootlog-pid1.png)

## Semaine 2 — Service web PHP et réseau

### Chaîne d'une requête

    Navigateur (Windows 192.168.218.1)
      -> VM Debian 192.168.218.150:8080
        -> QEMU hostfwd tcp::8080 -> 10.0.2.15:80   (réseau "user" + carte virtio-net-pci)
          -> httpd BusyBox (uid 33 www)
            -> /usr/bin/php-cgi (statique) exécute /var/www/index.php

### Composants ajoutés

| Élément | Rôle |
|---|---|
| `scripts/02b-php.sh` | compile `php-cgi` 8.4 en statique (`--disable-all`, sans CLI, sans opcache, sans PEAR, sans JIT PCRE) |
| `files/overlay/etc/httpd.conf` | associe `*.php` à `/usr/bin/php-cgi` |
| `files/overlay/etc/php/php.ini` | configuration PHP durcie |
| `files/overlay/var/www/` | site : `index.php` dynamique + `index.html` (redirection) |
| `files/overlay/usr/share/udhcpc/default.script` | applique l'IP, la route et le DNS reçus par DHCP |
| `files/init` | monte le réseau (`udhcpc` sur eth0) et lance `httpd` |

### Durcissement appliqué

- **Moindre privilège** : httpd ouvre le port 80 en root puis passe sous l'uid/gid 33 (`www`) ; php-cgi hérite de ces droits.
- **PHP minimal** : seules les extensions du cœur sont compilées ; binaire statique et strippé (5,8 Mo).
- **php.ini** : `expose_php=Off`, `display_errors=Off`, `allow_url_fopen/include=Off`, `disable_functions` (exec, system, shell_exec...), `open_basedir=/var/www:/proc:/tmp`, `file_uploads=Off`, limites mémoire/temps.
- **Échappement des entrées** : `htmlspecialchars()` sur toutes les données affichées — test `?nom=<script>alert(1)</script>` affiché comme texte, non exécuté.
- **Journaux** : `/var/log/httpd.log` (requêtes) et `/var/log/php_errors.log` (erreurs PHP, invisibles pour le client).

### Limites du httpd BusyBox

| Limite | Risque | Acceptable ? |
|---|---|---|
| Pas de HTTPS natif | identifiants et données circulent en clair, interception possible (MITM) | non pour une exposition réelle : placer un reverse proxy TLS devant, ou n'exposer qu'en réseau de confiance |
| Pas de virtual hosts | un seul site par instance | oui pour un équipement embarqué mono-usage |
| CGI simplifié : un processus php-cgi par requête | faible tenue en charge, déni de service facile | oui en labo ; non face à Internet sans limitation de débit |
| Pas de limitation de débit ni de connexions | DoS par saturation | à compenser par un pare-feu (iptables/nftables) |
| Authentification limitée (Basic) | mot de passe en base64, donc en clair sans TLS | non sans HTTPS |
| Index : la directive `I:` n'a pas fonctionné avec un `.php` | `/` renvoyait 404 | contourné par `index.html` qui redirige vers `index.php` |
| Pas de journalisation structurée ni de rotation | journaux en RAM, perdus au redémarrage | à externaliser (syslog distant) en production |

En résumé, ce serveur convient à une **interface d'administration locale** sur un réseau isolé, pas à une exposition directe sur Internet.

### Captures

`php-cgi` compilé en statique (ARM aarch64, 5,8 Mo) :

![php-cgi statique](docs/captures/s2-01-php-cgi-statique.png)

Boot avec bail DHCP (`10.0.2.15`) et httpd lancé sous l'utilisateur `www` (uid 33) :

![Boot avec DHCP](docs/captures/s2-02-boot-dhcp.png)
![httpd sous www](docs/captures/s2-03-httpd-www.png)

Première tentative : 404 sur `/` (limite de la directive `I:`), puis page PHP dynamique servie depuis le poste Windows :

![404 sur l'index](docs/captures/s2-04-index-404.png)
![Page PHP](docs/captures/s2-05-page-php.png)

Test XSS : le code injecté est affiché comme du texte, pas exécuté :

![Test XSS](docs/captures/s2-06-test-xss.png)

## Semaine 3 — Portage Raspberry Pi

Faute de Raspberry Pi physique, le portage est validé dans QEMU en mode **Raspberry Pi 3 Model B** (`-M raspi3b` : SoC BCM2837, UART PL011, USB DWC2, carte réseau USB). L'image de carte SD produite est celle qui serait écrite sur un vrai Pi.

### Étapes

| Script | Rôle |
|---|---|
| `scripts/06-rpi-kernel.sh` | clone le noyau **officiel** `github.com/raspberrypi/linux` (branche `rpi-6.12.y`, commit tracé dans `configs/kernel-rpi.commit`), configuration `bcm2711_defconfig` (Pi 3, Pi 4, Zero 2), compile `kernel8.img` + Device Trees + overlays |
| `scripts/07-sdcard.sh` | construit `sdcard.img` (256 Mo, MBR, une partition FAT32 de boot) sans droits root, avec `mkfs.vfat` + `mtools` + `sfdisk` |
| `scripts/08-qemu-rpi.sh` | démarre le Pi 3B émulé avec redirection du port 8080 vers le port 80 |

Contenu de la partition de boot : firmware du GPU (`bootcode.bin`, `start*.elf`, `fixup*.dat`, empreintes dans `configs/rpi-firmware.sha256`), `kernel8.img`, fichiers `.dtb`, `overlays/`, `initramfs.cpio.gz`, `config.txt`, `cmdline.txt`.

**L'initramfs est celui de la semaine 2 : BusyBox et php-cgi n'ont pas été recompilés.** Seul `/init` a évolué : il attend désormais la première carte filaire (`eth*`, `end*` ou `usb*`), car sur le Pi la carte réseau est sur le bus USB et apparaît quelques secondes après le boot (`usb0` dans QEMU, `eth0` sur un Pi 3 réel).

### Séquence de démarrage sur un vrai Pi

    GPU : ROM -> bootcode.bin -> start.elf (lit config.txt, applique les overlays)
      -> charge kernel8.img + bcm2710-rpi-3-b.dtb + initramfs.cpio.gz, passe cmdline.txt
        -> CPU ARM64 : noyau Linux -> /init (PID 1) -> udhcpc -> httpd + php-cgi

Dans QEMU, le firmware du GPU n'est pas exécuté : noyau, Device Tree et initramfs sont fournis directement.

### Incident traité : pas de console au démarrage

Symptôme : QEMU tourne, la page web répond plus tard, mais rien ne s'affiche. Diagnostic avec `earlycon` (sortie série dès les premières instructions) puis lecture des journaux :

    bcm2835-aux-uart 3f215040.serial: probe ... failed with error -22
    hci_uart_bcm serial0-0: probe ... failed with error -5
    Warning: unable to open an initial console.

- le **mini UART** (`ttyS0`) a besoin d'une horloge fournie par le firmware, absente dans QEMU ;
- le **PL011** (`ttyAMA0`) est attribué au **Bluetooth** par le Device Tree du Pi 3.

Correction : appliquer l'overlay `disable-bt` au Device Tree avec `fdtoverlay`, comme le fait le firmware d'un vrai Pi avec la ligne `dtoverlay=disable-bt` de `config.txt`. Le PL011 redevient la console (`console=ttyAMA0`).

### Résultat

    Carte : Raspberry Pi 3 Model B
    Noyau : 6.12.119-tp-arm64+ (aarch64)
    IP    : 10.0.2.15/24 (usb0)

La page PHP est accessible depuis Windows sur `http://192.168.218.150:8080/`.

### Captures

Noyau Raspberry Pi compilé et Device Trees de toute la gamme (Pi 3, 3B+, 4, Zero 2…) :

![Noyau Raspberry Pi](docs/captures/s3-01-noyau-rpi-dtb.png)

Image de carte SD : partition FAT32 amorçable avec firmware, noyau, initramfs et configuration :

![Image SD](docs/captures/s3-02-image-sd.png)

Diagnostic de l'absence de console grâce à `earlycon` :

![Diagnostic console](docs/captures/s3-03-diagnostic-console.png)

Démarrage sur le Raspberry Pi 3 Model B émulé : carte SD détectée, DHCP sur `usb0`, bannière :

![Boot Raspberry Pi 3](docs/captures/s3-04-boot-rpi3.png)

Page PHP servie par le « Pi » (noyau `6.12.119-tp-arm64+`, date au 01/01/1970 faute de RTC) :

![Page PHP sur le Pi](docs/captures/s3-05-page-php-rpi.png)

### Limites et pistes d'amélioration

| Constat | Explication | Amélioration |
|---|---|---|
| Date au 01/01/1970 | le Pi n'a **pas d'horloge RTC** sauvegardée | client NTP au démarrage (`ntpd` de BusyBox) ou module RTC ; sans heure correcte, journaux faux et certificats TLS refusés |
| `kernel8.img` de 68 Mo | `CONFIG_MODULES=n` intègre tous les pilotes prévus en modules | ne garder que les pilotes du matériel présent : noyau plus léger et **surface d'attaque réduite** |
| Pas de Wi-Fi ni de Bluetooth | firmware non fourni, pilotes inutiles | volontaire : moins de services exposés |
| Validation en émulation | pas de Pi disponible | `sdcard.img` prête à être écrite avec Raspberry Pi Imager ; prévoir un câble série USB-TTL (GPIO 14/15, 115200 bauds) pour suivre le boot |

## Avancement

- [x] Semaine 1 — toolchain, noyau arm64, BusyBox statique, `/init`, initramfs, boot QEMU
- [x] Semaine 2 — réseau VirtIO, PHP-CGI statique, httpd BusyBox, accès depuis le réseau
- [x] Semaine 3 — portage Raspberry Pi (QEMU raspi3b), DHCP (udhcpc), image SD
