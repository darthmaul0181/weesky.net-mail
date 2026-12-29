# Déployer sans donner root — mise en place sur le serveur

À jouer **une fois**. Après, le service tourne sous un compte dédié, et le compte de déploiement
`github` ne peut lancer en root que [`deploy-webmail`](../../tools/deploy/deploy-webmail.sh).

| | Service | Compte | Dossier |
|---|---|---|---|
| Prod | `scotty.microservice` | `scotty` | `/var/www/admin/mail` |
| Dev | `scotty.microservice-dev` | `scotty-dev` | `/var/www/admin/mail-dev` |

Deux comptes, car un push sur n'importe quelle branche déploie sur dev : ce code ne doit pas pouvoir
lire les clés de session de la prod. Toutes les commandes se lancent en root sur le serveur web.

## 1. Fermer les dossiers parents

Relevé le 2026-12-29 : `/data/www` (`/var/www`) est modifiable par tous les comptes, et
`/data/www/admin` par `www-data`, le compte des sites PHP. Chacun peut donc y remplacer le dossier du
webmail, que root exécute. `deploy-webmail` refuse de tourner tant que c'est le cas.

```bash
ls -la /data/www /data/www/admin                     # noter l'état actuel
systemctl list-units --all '*snoopy*'                # l'ancien service ne doit plus exister
chmod g-w,o-w /data/www /data/www/admin
ls -ld /data /data/www /data/www/admin               # root, sans w pour le groupe ni les autres
```

Seule conséquence : root devient le seul à pouvoir créer, renommer ou supprimer un dossier directement
sous ces deux-là. Le contenu des sites garde ses droits.

Déjà vérifié : aucun fichier ajouté à la main dans les dossiers `scotty.microservice`, remplacés en
entier à chaque déploiement ; réglages dans `/etc/scotty.microservice`, lus par systemd (root).

## 2. Comptes, script et droits

L'ancienne ligne `sudo` reste en place jusqu'à l'étape 5.

```bash
useradd --system --no-create-home --shell /usr/sbin/nologin scotty
useradd --system --no-create-home --shell /usr/sbin/nologin scotty-dev
install -o root -g root -m 755 deploy-webmail.sh /usr/local/sbin/deploy-webmail
echo 'github ALL=(root) NOPASSWD: /usr/local/sbin/deploy-webmail' > /etc/sudoers.d/deploy-webmail
chmod 440 /etc/sudoers.d/deploy-webmail
visudo -c
```

## 3. Dev

Enchaîner jusqu'au déploiement : entre les deux, un redémarrage du service échouerait.

```bash
chown root:root /var/www/admin/mail-dev && chmod 755 /var/www/admin/mail-dev
mkdir -p /etc/systemd/system/scotty.microservice-dev.service.d
cat > /etc/systemd/system/scotty.microservice-dev.service.d/account.conf <<'CONF'
[Service]
User=scotty-dev
Group=scotty-dev
# .NET keeps the lock of the log files in ~/.dotnet: without a home, nothing is logged
Environment=HOME=/var/lib/scotty.microservice-dev
# Its own keys, instead of the ones prod uses
StateDirectory=
StateDirectory=scotty.microservice-dev
StateDirectoryMode=0700
# The service always writes to /var/log/scotty.microservice: give dev its own folder behind that path
LogsDirectory=
LogsDirectory=scotty.microservice-dev
LogsDirectoryMode=0750
BindPaths=/var/log/scotty.microservice-dev:/var/log/scotty.microservice
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=full
ProtectHome=true
CONF
systemctl daemon-reload
```

Avant ce réglage, prod et dev partageaient aussi `StateDirectory=scotty.microservice`, donc les mêmes
clés de session.

GitHub › Actions › `deploy` › **Run workflow** sur la branche. Un push ne suffit pas : ce changement
ne touche ni le frontend ni l'API, donc rien ne se déploierait. Puis :

```bash
systemctl show -p User,ActiveState,StateDirectory scotty.microservice-dev    # scotty-dev, active, …-dev
ls -ld /var/lib/scotty.microservice    # toujours root à ce stade
journalctl -u scotty.microservice-dev -n 30 --no-pager
ls -l /var/log/scotty.microservice-dev
```

Dev reçoit de nouvelles clés : tout le monde y est déconnecté, et les secrets chiffrés dans sa base
sont à ressaisir (comptes externes, fournisseurs OAuth, compte du calendrier).

Sur le webmail de dev : se connecter, lire et envoyer un mail avec une pièce jointe, ouvrir le
calendrier et les contacts.

## 4. Prod

Fusionner la branche, puis enchaîner :

```bash
chown root:root /var/www/admin/mail && chmod 755 /var/www/admin/mail
mkdir -p /etc/systemd/system/scotty.microservice.service.d
cat > /etc/systemd/system/scotty.microservice.service.d/account.conf <<'CONF'
[Service]
User=scotty
Group=scotty
# .NET keeps the lock of the log files in ~/.dotnet: without a home, nothing is logged
Environment=HOME=/var/lib/scotty.microservice
LogsDirectory=
LogsDirectory=scotty.microservice
LogsDirectoryMode=0750
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=full
ProtectHome=true
CONF
systemctl daemon-reload
```

**Run workflow** sur `master`, puis les mêmes vérifications que pour dev.

## 5. Retirer les anciens droits

```bash
rm /etc/sudoers.d/github      # find, chmod, chown, systemctl, tar : remplacé par deploy-webmail
visudo -c
sudo -l -U github                                                   # deploy-webmail seulement
runuser -u github -- sudo -n find /etc/hostname -exec whoami \;     # refusé
```

Une branche partie d'un `master` plus ancien ne peut plus déployer sur dev : la mettre à jour.

## Revenir en arrière

- **Le service ne démarre pas sous son compte :** dans son `account.conf`, mettre
  `User=root` et `Group=root`, puis `systemctl daemon-reload && systemctl restart <service>`. Ne pas
  supprimer le fichier : dev reprendrait le dossier de clés de la prod, et en changerait le propriétaire.
- **La nouvelle version est mauvaise :** la précédente est à côté, dans `scotty.microservice.old` et
  `account.frontend.old`. Échanger les deux dossiers et redémarrer. Une migration de schéma, elle,
  ne s'annule pas.
