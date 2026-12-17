-- fluid-ng: the "onlyoffice" database in Zimbra's MariaDB (port 7306), as zcsplus does.
-- Follows the MySQL schema of ONLYOFFICE Document Server, taken unchanged.

CREATE DATABASE IF NOT EXISTS `onlyoffice` DEFAULT CHARACTER SET utf8 DEFAULT COLLATE utf8_general_ci;

GRANT ALL PRIVILEGES ON `onlyoffice`.* TO 'zimbra';
FLUSH PRIVILEGES;

USE `onlyoffice`;

