package main

// offered are the modules the screens offer, in this order, all ticked at first. The names are for a person: the package name is the
// installer's business. The two-factor module is installed without being shown, and stays off.
var offered = []string{"front", "admin", "gateway", "eas", "spell", "convert"}

// texts are the screens' words, English and French. The installer sends identifiers and an English sentence; the French is here.
var texts = map[string]map[string]string{
	"en": {
		"title": "Fluid-NG installer", "stepof": "Step %d of %d",
		"s_check": "Check", "s_nameh": "Name", "s_modsh": "Modules", "s_sumh": "Summary", "s_run": "Installation",
		"check_intro": "Checking this machine before anything is changed.",
		"checking":    "Checking...",
		"check_ok":    "The check passed. Nothing has been changed yet.",
		"check_ko":    "The check found something to fix. Nothing has been changed.",
		"help_check":  "enter: go on  -  ctrl+c: quit",
		"help_hosts":  "enter: back to the name  -  ctrl+c: quit",
		"help_file":   "{ud}: choose  -  enter: confirm  -  ctrl+c: quit", "s_out": "to remove:", "s_in": "to add:",
		"part":          "Lines %d to %d of %d  -  {ud}: see the others",
		"help_check_ko": "r: check again  -  l: show the whole output  -  q: quit",

		"file_exists": "Answers already given", "file_exists_d": "%s exists. Take them up, or start again? Starting again keeps a copy of the file.",
		"file_resume": "Take them up", "file_again": "Start again",

		"ask_host": "Full name of this server", "ask_host_d": "As other machines reach it, for example mail.example.org.",
		"ask_domain": "Mail domain", "ask_domain_d": "What comes after the @ of the addresses. The administrator will be admin@ followed by it.",
		"bad_name":     "%q is not a full name such as mail.example.org.",
		"warn_resolve": "Nothing resolves %s yet. The installation can write its line in the hosts file; check the DNS for the other machines.",

		"ask_modules": "What to install", "ask_modules_d": "All are ticked. Space ticks or unticks, enter goes on, esc goes back.",
		"m_front": "Webmail", "m_admin": "Administration console",
		"m_gateway": "AI tools connection (MCP, read only)", "m_eas": "Phones (ActiveSync)",
		"m_spell": "Spell checker of the classic webmail", "m_convert": "Attachment preview and search",
		"none_sel": "Tick at least one module.",
		"no_spell": "Classic webmail without a spell checker.", "no_convert": "No preview of attachments and no search inside them.",

		"t_sum": "Summary", "s_name": "Server", "s_domain": "Mail domain", "s_admin": "administrator", "s_mods": "Modules",
		"s_hosts":       "Change in the hosts file",
		"sum_time":      "The installation takes about 40 minutes. Your answers are saved in %s.",
		"hosts_refused": "The hosts file cannot take this name as it is:",
		"ask_go":        "Start the installation?", "install": "Install", "back": "Back",

		"run_note":   "Do not close this window if you can help it. If the connection drops, the installation goes on: run the installer again to follow it.",
		"run_follow": "An installation is running: you follow it. Quitting this window does not stop it.",
		"r_prep":     "Preparation", "r_zimbra": "Installing Zimbra", "r_modules": "Installing the modules", "r_configure": "Setting everything up", "r_status": "Final checks",
		"elapsed": "Time elapsed:", "log_title": "Detail (last lines):", "help_run": "l: show or hide the detail  -  q: leave (the installation goes on)",
		"quit_run": "Leave the screens? The installation goes on without them; run the installer again to follow it.",

		"fail_title":         "The installation stopped.",
		"fail_why":           "Why: %s",
		"fail_do_title":      "What to do:",
		"fail_resume":        "Run it again: it takes up where it stopped, and what is done is left as it is.",
		"fail_noresume":      "Fix this first, then run it again.",
		"fail_log":           "The whole detail is in %s (send it if you ask for help).",
		"help_fail":          "r: try again now  -  l: show the detail  -  q: quit",
		"help_fail_noresume": "l: show the detail  -  q: quit",

		"done_title": "Installation finished.",
		"done_web":   "Webmail", "done_con": "Console",
		"done_account": "Account", "done_pw": "The password of this account is in %s (it is not shown).",
		"done_next": "The browser warns about the certificate the server signed itself: check the address, then accept it.",
		"done_7071": "Zimbra's old console (7071) is closed to the network; to open it: see the page \"Open the old Zimbra console\" of the documentation.",
		"done_time": "Installed in %s.", "help_done": "enter: finish",

		"running":   "An installation is running on this server (started another way). Follow it in /var/log/fluid-ng-installer.log; run the installer again when it has finished.",
		"installed": "Zimbra is already installed on this server. The screens are for a first installation. Commands: configure, status, full-upgrade (docs/installeur.md).",
		"need_root": "The screens run as root: sudo ./fluid-ng-installer",
		"quit_ask":  "Quit the installer? Nothing has been changed.", "yn": "y/n",
		"small":     "The window is too small: enlarge it to at least 80 columns and 24 lines.",
		"help_name": "enter: continue  -  esc: back  -  ctrl+c: quit", "help_mods": "space: tick or untick  -  {ud}: move  -  enter: continue  -  esc: back  -  ctrl+c: quit", "help_sum": "{lr}: choose  -  enter: confirm  -  esc: back  -  ctrl+c: quit", "k_back": "back", "k_next": "continue", "k_prev": "previous", "k_move": "move",
		"k_toggle": "tick/untick", "k_toggle2": "choose",
	},
	"fr": {
		"title": "Installeur Fluid-NG", "stepof": "Étape %d sur %d",
		"s_check": "Contrôle", "s_nameh": "Nom", "s_modsh": "Modules", "s_sumh": "Résumé", "s_run": "Installation",
		"check_intro": "Vérification de cette machine, avant tout changement.",
		"checking":    "Vérification en cours...",
		"check_ok":    "La vérification est passée. Rien n'a encore été changé.",
		"check_ko":    "La vérification a trouvé de quoi corriger. Rien n'a été changé.",
		"help_check":  "entrée : continuer  -  ctrl+c : quitter",
		"help_hosts":  "entrée : revenir au nom  -  ctrl+c : quitter",
		"help_file":   "{ud} : choisir  -  entrée : confirmer  -  ctrl+c : quitter", "s_out": "à retirer :", "s_in": "à écrire :",
		"part":          "Lignes %d à %d sur %d  -  {ud} : voir les autres",
		"help_check_ko": "r : vérifier à nouveau  -  l : voir toute la sortie  -  q : quitter",

		"file_exists": "Réponses déjà données", "file_exists_d": "%s existe. Les reprendre, ou recommencer ? Recommencer en garde une copie.",
		"file_resume": "Les reprendre", "file_again": "Recommencer",

		"ask_host": "Nom complet de ce serveur", "ask_host_d": "Tel que les autres machines l'atteignent, par exemple mail.example.org.",
		"ask_domain": "Domaine de messagerie", "ask_domain_d": "Ce qui suit l'@ des adresses. L'administrateur sera admin@ suivi de ce domaine.",
		"bad_name":     "« %s » n'est pas un nom complet comme mail.example.org.",
		"warn_resolve": "Rien ne résout encore %s. L'installation peut écrire sa ligne dans le fichier hosts ; vérifiez le DNS pour les autres machines.",

		"ask_modules": "Quoi installer", "ask_modules_d": "Tout est coché. Espace coche ou décoche, entrée continue, échap revient.",
		"m_front": "Webmail", "m_admin": "Console d'administration",
		"m_gateway": "Connexion d'outils d'IA (MCP, lecture seule)", "m_eas": "Téléphones (ActiveSync)",
		"m_spell": "Correcteur orthographique du webmail classique", "m_convert": "Aperçu et recherche dans les pièces jointes",
		"none_sel": "Cochez au moins un module.",
		"no_spell": "Webmail classique sans correcteur orthographique.", "no_convert": "Pas d'aperçu des pièces jointes ni de recherche dedans.",

		"t_sum": "Résumé", "s_name": "Serveur", "s_domain": "Domaine de messagerie", "s_admin": "administrateur", "s_mods": "Modules",
		"s_hosts":       "Changement dans le fichier hosts",
		"sum_time":      "L'installation dure environ 40 minutes. Vos réponses sont gardées dans %s.",
		"hosts_refused": "Le fichier hosts ne peut pas prendre ce nom tel quel :",
		"ask_go":        "Lancer l'installation ?", "install": "Installer", "back": "Retour",

		"run_note":   "Ne fermez pas cette fenêtre si possible. Si la connexion tombe, l'installation continue : relancez l'installeur pour la suivre.",
		"run_follow": "Une installation est en cours : vous la suivez. Quitter cette fenêtre ne l'arrête pas.",
		"r_prep":     "Préparation", "r_zimbra": "Installation de Zimbra", "r_modules": "Installation des modules", "r_configure": "Mise en place de l'ensemble", "r_status": "Vérifications finales",
		"elapsed": "Temps écoulé :", "log_title": "Détail (dernières lignes) :", "help_run": "l : montrer ou cacher le détail  -  q : partir (l'installation continue)",
		"quit_run": "Quitter les écrans ? L'installation continue sans eux ; relancez l'installeur pour la suivre.",

		"fail_title":         "L'installation s'est arrêtée.",
		"fail_why":           "Pourquoi : %s",
		"fail_do_title":      "Que faire :",
		"fail_resume":        "Relancez l'installeur : il reprend là où il s'est arrêté, et ce qui est fait reste tel quel.",
		"fail_noresume":      "Corrigez d'abord ce point, puis relancez l'installeur.",
		"fail_log":           "Le détail complet est dans %s (joignez-le si vous demandez de l'aide).",
		"help_fail":          "r : réessayer maintenant  -  l : voir le détail  -  q : quitter",
		"help_fail_noresume": "l : voir le détail  -  q : quitter",

		"done_title": "Installation terminée.",
		"done_web":   "Webmail", "done_con": "Console",
		"done_account": "Compte", "done_pw": "Le mot de passe de ce compte est dans %s (il n'est pas affiché).",
		"done_next": "Le navigateur signale le certificat que le serveur s'est signé lui-même : vérifiez l'adresse, puis acceptez-le.",
		"done_7071": "L'ancienne console de Zimbra (7071) est fermée au réseau ; pour l'ouvrir : voir la page « Ouvrir l'ancienne console de Zimbra » de la documentation.",
		"done_time": "Installé en %s.", "help_done": "entrée : terminer",

		"running":   "Une installation est en cours sur ce serveur (lancée autrement). Suivez-la dans /var/log/fluid-ng-installer.log ; relancez l'installeur quand elle est finie.",
		"installed": "Zimbra est déjà installé sur ce serveur. Les écrans servent à une première installation. Commandes : configure, status, full-upgrade (docs/installeur.md).",
		"need_root": "Les écrans se lancent en root : sudo ./fluid-ng-installer",
		"quit_ask":  "Quitter l'installeur ? Rien n'a été changé.", "yn": "o/n",
		"small":     "La fenêtre est trop petite : agrandissez-la à au moins 80 colonnes et 24 lignes.",
		"help_name": "entrée : continuer  -  échap : retour  -  ctrl+c : quitter", "help_mods": "espace : cocher ou décocher  -  {ud} : se déplacer  -  entrée : continuer  -  échap : retour  -  ctrl+c : quitter", "help_sum": "{lr} : choisir  -  entrée : confirmer  -  échap : retour  -  ctrl+c : quitter", "k_back": "retour", "k_next": "continuer", "k_prev": "précédent", "k_move": "se déplacer",
		"k_toggle": "cocher/décocher", "k_toggle2": "choisir",
	},
}

// reasonText is what a failure says in French, by the installer's stable identifier: why, and what to do. A reason not here shows the
// installer's own English sentence and hint.
var reasonText = map[string][2]string{
	"not_root":             {"L'installeur doit tourner en root.", "Relancez-le avec sudo."},
	"system_unsupported":   {"Ce système n'est pas pris en charge.", "Utilisez Ubuntu 24.04 ou 22.04, 64 bits."},
	"hostname":             {"Le nom du serveur n'est pas un nom complet valable.", "Donnez un nom comme mail.example.org."},
	"dns":                  {"Le nom du serveur ne mène nulle part : ni le DNS ni le fichier hosts ne lui donnent d'adresse.", "Faites résoudre ce nom (DNS), ou laissez l'installeur écrire sa ligne dans hosts."},
	"hosts_loopback":       {"Le fichier hosts range ce nom sur une adresse de bouclage.", "Corrigez la ligne du fichier hosts : l'adresse du serveur, pas 127.0.0.1."},
	"hosts_refused":        {"Le fichier hosts ne peut pas prendre le nom du serveur tel quel.", "Écrivez à la main la ligne que l'installeur indique, puis relancez."},
	"hosts_loopback_first": {"Dans le fichier hosts, 127.0.0.1 ne commence pas par localhost.", "Remettez localhost en premier sur la ligne de 127.0.0.1."},
	"memory":               {"Il n'y a pas assez de mémoire.", "Prévoyez la mémoire que demande la documentation."},
	"archive":              {"L'archive ou son dossier ne convient pas.", "Lisez ci-dessous la ligne qui parle de l'archive, corrigez, puis relancez."},
	"ports_busy":           {"Un port du courrier ou du web est déjà pris par un autre service.", "Arrêtez ce service, ou installez sur une machine neuve."},
	"nft_missing":          {"Le pare-feu (nftables) manque.", "Installez le paquet nftables, puis relancez."},
	"python3_missing":      {"Python 3 manque.", "Installez python3, puis relancez."},
	"no_perl":              {"Perl manque.", "Installez perl, puis relancez."},
	"no_syslog":            {"Le service de journaux système manque.", "Installez rsyslog, puis relancez."},
	"opt_symlink":          {"/opt est un lien : Zimbra ne s'y installera pas.", "Remplacez ce lien par un vrai dossier, puis relancez."},
	"disk":                 {"Il n'y a pas assez de place sur le disque.", "Libérez de la place dans /tmp ou /opt/zimbra, puis relancez."},
	"zimbra_user":          {"L'utilisateur « zimbra » existe déjà sans Zimbra : l'installation ne peut pas le reprendre.", "Supprimez-le, ou installez sur une machine neuve."},
	"repo_unsigned":        {"Le dépôt n'est pas signé par la clé attendue.", "Vérifiez la clé du dépôt (le fichier de l'archive, ou APT_KEY dans le fichier de réponses), puis relancez."},
	"package_missing":      {"Un paquet attendu manque dans le dépôt.", "Vérifiez que le dépôt est celui de cette archive, puis relancez."},
	"apt_busy":             {"Un autre outil d'installation de paquets travaille déjà sur cette machine.", "Attendez qu'il ait fini, puis relancez."},
	"disk_full":            {"Le disque est plein.", "Libérez de la place dans /tmp ou /opt/zimbra, puis relancez : l'installeur reprend là où il s'est arrêté."},
	"installsh_failed":     {"L'installation de Zimbra a échoué.", "Lisez la ligne d'échec dans le journal ci-dessous, corrigez, puis relancez."},
	"installsh_stopped":    {"L'installation de Zimbra s'est arrêtée d'elle-même.", "Lisez les dernières lignes du journal ci-dessous, corrigez, puis relancez."},
	"repo_403":             {"La source des logiciels refuse l'accès (403).", "Vérifiez que l'adresse du serveur est autorisée, puis relancez."},
	"repo_429":             {"La source des logiciels demande d'attendre (trop de demandes).", "Attendez quelques minutes, puis relancez."},
	"repo_5xx":             {"La source des logiciels est en panne de son côté.", "Réessayez plus tard : relancez l'installeur."},
	"repo_unreachable":     {"La source des logiciels ne répond pas.", "Vérifiez que ce serveur joint Internet, puis relancez : l'installeur reprend là où il s'est arrêté."},
	"repo_4xx":             {"La source des logiciels refuse la demande.", "Vérifiez l'adresse de la source (APT_URI) et la clé, puis relancez."},
	"status_faults":        {"Le contrôle final a trouvé des défauts.", "Lisez les lignes du détail, corrigez, puis relancez."},
	"error":                {"L'installation s'est arrêtée sur une erreur.", "Lisez les dernières lignes du journal ci-dessous, puis relancez."},
}

// noteText is what a note of the installer says in French, by the start of its English sentence (a note has no identifier).
var noteText = [][2]string{
	{"Waiting for Ubuntu's automatic updates", "Les mises à jour automatiques d'Ubuntu sont en cours : l'installeur les attend et reprend seul. Rien à faire."},
	{"Ubuntu's automatic updates have ended", "Les mises à jour automatiques d'Ubuntu sont finies : l'installation continue."},
	{"Waiting for Zimbra to restart its proxy", "Zimbra redémarre son relais web avec les nouveaux réglages (deux minutes et demie au plus)."},
	{"The proxy has restarted", "Le relais web a redémarré : l'installation continue."},
	{"A module did not install", "Un module ne s'est pas installé : nouvel essai dès que le relais web répond."},
	{"The proxy was not restarted", "Le relais web n'a pas été redémarré : l'installation continue."},
}
