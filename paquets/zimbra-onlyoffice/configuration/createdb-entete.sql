-- zcs-ng : base « onlyoffice » dans le MariaDB de Zimbra (port 7306), comme zcsplus.
-- Suit le schéma MySQL d'ONLYOFFICE Document Server, repris tel quel.

CREATE DATABASE IF NOT EXISTS `onlyoffice` DEFAULT CHARACTER SET utf8 DEFAULT COLLATE utf8_general_ci;

GRANT ALL PRIVILEGES ON `onlyoffice`.* TO 'zimbra';
FLUSH PRIVILEGES;

USE `onlyoffice`;

