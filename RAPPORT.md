# Rapport technique — Linux embarqué ARM64

**Projet :** BusyBox, PHP et noyau ARM64 — de la VM QEMU au Raspberry Pi
**Auteur :** Matthieu (matthieu1899) — La Plateforme
**Dépôt :** https://github.com/matthieu1899/tp-arm64-busybox

---

## 1. Objectif et démarche

L'objectif était de construire *from scratch* une distribution Linux minimale pour ARM64, sans outil de build automatisé (ni Buildroot ni Yocto), à partir des sources officielles du noyau Linux, de BusyBox et de PHP. Le système devait ensuite fournir une page web PHP accessible depuis le réseau.

La démarche a suivi trois étapes :

| Étape | Résultat |
|---|---|
| Semaine 1 — socle système | noyau 6.12 arm64 + BusyBox statique + `/init` + initramfs ; démarrage dans QEMU (`virt`) jusqu'au shell, en 4 s |
| Semaine 2 — service web | `php-cgi` statique + httpd BusyBox + réseau VirtIO/DHCP ; page PHP consultée depuis le poste Windows |
| Semaine 3 — Raspberry Pi | noyau officiel Raspberry Pi + Device Trees + image de carte SD ; démarrage sur un **Raspberry Pi 3 Model B émulé** (`-M raspi3b`) et page PHP servie |

Aucun Raspberry Pi physique n'étant disponible, le portage a été validé en émulation. L'image `sdcard.img` produite est prête à être écrite sur une carte SD.

**Environnement :** VM Debian 13 (x86_64) sous VMware Workstation, 4 vCPU et 3 Go de RAM, compilateur croisé `aarch64-linux-gnu-gcc` 14.2, QEMU 10.

---

## 2. Choix d'administration : une chaîne de build reproductible

- **Compilation croisée** : la VM x86_64 produit des binaires ARM64 avec le compilateur croisé fourni par Debian. Sa version est figée par apt, sans toolchain téléchargée à la main.
- **Versions figées** dans `scripts/env.sh` : noyau 6.12, BusyBox 1.36.1, PHP 8.4.25, branche `rpi-6.12.y`.
- **Intégrité des sources** : les archives du noyau et de BusyBox sont vérifiées par **SHA-256** avant compilation. Le commit exact du noyau Raspberry Pi est enregistré dans `configs/kernel-rpi.commit`, et les empreintes du firmware du Pi dans `configs/rpi-firmware.sha256`.
- **Configurations sauvegardées** dans `configs/` : `.config` du noyau et de BusyBox, options de `configure` de PHP. Relancer les scripts reproduit le même système.
- **Un script par étape**, numérotés de `00` à `08`, avec `set -euo pipefail` : le build s'arrête dès la première erreur.
- **Pas de droits root pour le build** : l'initramfs est créé avec `fakeroot`, qui attribue `root:root` aux fichiers et crée `/dev/console`. L'image SD est construite avec `mtools` et `sfdisk` directement dans un fichier, sans montage.
- **Snapshots VMware** à chaque étape validée, pour pouvoir revenir en arrière sans tout recompiler.

---

## 3. Sécurisation et réduction de la surface d'attaque

| Mesure | Effet |
|---|---|
| **Binaires statiques** (BusyBox, php-cgi) et **strippés** | aucune bibliothèque partagée sur la cible : pas de détournement par `LD_PRELOAD`, pas de dépendance cassée ; symboles de débogage retirés |
| **Pas de gestionnaire de paquets** | système figé à la compilation ; aucune installation de logiciel possible depuis la cible |
| **Noyau sans modules** (`CONFIG_MODULES=n`) | impossible de charger un module noyau à chaud |
| **PHP minimal** (`--disable-all`, sans CLI, sans opcache, sans PEAR) | seul le cœur du langage est présent |
| **Moindre privilège** | httpd ouvre le port 80 en root puis passe sous l'uid/gid 33 (`www`) ; php-cgi hérite de ces droits limités |
| **php.ini durci** | `expose_php`, `display_errors`, `allow_url_fopen/include` et `file_uploads` désactivés ; `disable_functions` (exec, system, shell_exec…) ; `open_basedir` ; limites mémoire et temps |
| **Échappement des entrées** | `htmlspecialchars()` sur toute donnée affichée ; le test `?nom=<script>alert(1)</script>` s'affiche comme du texte |
| **`/tmp` et `/run` en `nosuid,nodev`** | un fichier déposé ne peut ni obtenir de droits root, ni servir de faux périphérique |
| **Pas de Wi-Fi ni de Bluetooth** | moins d'interfaces exposées |

**Exposition réseau maîtrisée.** En semaine 2, la cible n'est joignable que via la redirection de port de QEMU (`hostfwd`, port 8080 de la VM vers le port 80 de la cible). Aucun autre service n'écoute : pas de SSH ni de telnet sur la cible.

---

## 4. Limites du serveur httpd BusyBox

| Limite | Risque | Acceptable en exposition réelle ? |
|---|---|---|
| Pas de HTTPS natif | données en clair, interception (MITM) | **non** : il faut un reverse proxy TLS devant, ou un réseau de confiance |
| CGI : un processus `php-cgi` par requête | faible tenue en charge, déni de service | non face à Internet ; acceptable en usage local |
| Pas de limitation de débit ni de connexions | saturation (DoS) | à compenser par un pare-feu (nftables) |
| Authentification Basic uniquement | mot de passe lisible sans TLS | non sans HTTPS |
| Pas de virtual hosts | un seul site | oui pour un équipement mono-usage |
| Gestion de l'index limitée | `/` renvoyait 404 avec `I:index.php` | contourné par un `index.html` de redirection |
| Journaux en RAM, sans rotation | perdus au redémarrage | à envoyer vers un syslog distant |

**Conclusion :** ce serveur convient à une **interface d'administration locale sur un réseau isolé**, pas à une exposition directe sur Internet.

---

## 5. Incidents diagnostiqués

### 5.1 Script BusyBox interrompu en silence (`pipefail`)
- **Symptôme** : la config BusyBox n'était pas sauvegardée et la vérification « statique » n'avait pas eu lieu, alors que le système démarrait.
- **Cause** : `yes "" | make oldconfig` sous `set -o pipefail`. Quand `make` se termine, `yes` est tué par SIGPIPE, ce qui fait échouer tout le script. La compilation avait en réalité été faite plus tard par `make install`.
- **Correction** : `{ yes "" || true; } | make oldconfig`. Le script vérifie maintenant avec `file` que le binaire est statique.

### 5.2 Erreur 404 sur la page d'accueil
- **Symptôme** : `/index.php` fonctionnait, mais `/` renvoyait 404.
- **Cause** : la directive `I:index.php` du httpd BusyBox ne permet pas de servir un script interprété comme index.
- **Correction** : suppression de la directive, et ajout d'un `index.html` qui redirige vers `index.php`.

### 5.3 Aucune console sur le Raspberry Pi 3 émulé
- **Symptôme** : le noyau tournait (les messages de QEMU montraient la détection USB), mais rien ne s'affichait.
- **Diagnostic** : l'option `earlycon` force une sortie série dès les premières instructions. La lecture des journaux de boot a montré trois erreurs :
  - `bcm2835-aux-uart ... failed with error -22` : le mini UART (`ttyS0`) attend une horloge fournie par le firmware, absent dans QEMU ;
  - `hci_uart_bcm serial0-0 ... failed` : le PL011 (`ttyAMA0`) est attribué au Bluetooth par le Device Tree ;
  - `Warning: unable to open an initial console`.
- **Correction** : application de l'overlay `disable-bt` au Device Tree avec `fdtoverlay`, comme le firmware le fait sur un vrai Pi avec `dtoverlay=disable-bt` dans `config.txt`. La console passe par `ttyAMA0`.

### 5.4 Carte réseau USB nommée `usb0`
Sur le Pi, la carte réseau est sur le bus USB : elle apparaît quelques secondes après le boot et, dans QEMU, s'appelle `usb0`. `/init` attend maintenant la première interface filaire (`eth*`, `end*` ou `usb*`) au lieu de supposer `eth0`. Le même initramfs fonctionne ainsi sur les deux machines.

---

## 6. Supervision minimale

- Journal du noyau copié au démarrage dans `/var/log/boot.log`.
- Requêtes HTTP dans `/var/log/httpd.log`, erreurs PHP dans `/var/log/php_errors.log` (jamais affichées au client).
- Bannière de démarrage : modèle de carte, version du noyau, IP obtenue, temps de boot.
- Console série pour le diagnostic : `earlycon` pour les plantages précoces.

---

## 7. Bilan et pistes d'amélioration

Les trois livrables sont atteints. Le système démarre sur deux machines ARM64 différentes, une carte générique QEMU et un Raspberry Pi 3B émulé, avec **le même initramfs, sans recompiler BusyBox ni PHP** : c'est l'intérêt de la compilation statique.

| Constat | Amélioration proposée |
|---|---|
| Date au 01/01/1970 : le Pi n'a pas d'horloge RTC | client NTP au démarrage (`ntpd` de BusyBox) ou module RTC ; sinon journaux mal horodatés et certificats TLS refusés |
| `kernel8.img` de 68 Mo : sans modules, tous les pilotes prévus en modules sont intégrés | configuration réduite au matériel du Pi : noyau plus léger et surface d'attaque réduite |
| Pas de HTTPS | reverse proxy TLS, ou serveur web plus complet si exposition réelle |
| Validation en émulation | test sur un Pi physique avec câble série USB-TTL (GPIO 14/15, 115200 bauds) |
| Pas de pare-feu sur la cible | règles nftables limitant l'accès au port 80 au réseau d'administration |

Les captures d'écran de chaque étape sont dans [`docs/captures/`](docs/captures/) et commentées dans le [README](README.md).
