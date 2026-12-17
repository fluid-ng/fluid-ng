# Prints what a recipe of Zimbra/packages expects, without building: make -f Makefile -f imprimer.mk imprimer
imprimer:
	@echo "psrc_file=$(psrc_file)"
	@echo "platform_dir=$(PLATFORM_DIR)"
	@echo "pvers=$(pvers)"
	@echo "zname=$(zname)"
	@echo "purl=$(purl)"
	@echo "psrc_extra=$(psrc_extra)"
	@echo "makefiles=$(MAKEFILE_LIST)"
	@echo "pkg_iteration=$(PKG_ITERATION)"
	@echo "pkg_append=$(PKG_APPEND)"
	@echo "pkg_os_tag=$(PKG_OS_TAG)"
	@echo "pname=$(pname)"
	@echo "pname_lc=$(pname_lc)"
