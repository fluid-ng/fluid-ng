#!/bin/bash
# Essay of zm-ajax 0003: the web client has a text for mail.SEND_ABORTED_SENDING_LIMIT (zm-mailbox 0088), in
# English (the fallback of every language) and in French, read the way the client reads it (java.util.Properties).
#   outils/zm-ajax/essais/message-limite.sh <zm-ajax git tree> [revision, default HEAD]
# Needs javac 8 (the build container has it). Red on the series without 0003 (HEAD~1), green with it.
set -u
Z=$(cd "${1:?zm-ajax tree}" && pwd); REV=${2:-HEAD}
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
M=WebRoot/messages
for f in ZMsg.properties ZMsg_fr.properties ZMsg_de.properties; do git -C "$Z" show "$REV:$M/$f" > "$T/$f" || { echo "ÉCHEC: $f absent de $REV"; exit 1; }; done
cat > "$T/Check.java" <<'JAVA'
import java.io.*;
import java.util.Properties;

public class Check {
    static int nb = 0, ko = 0;
    static void t(String name, boolean ok) { nb++; if (!ok) ko++; System.out.println((ok ? "ok    " : "ÉCHEC ") + name); }
    static Properties load(String f) throws Exception {
        Properties p = new Properties();
        try (InputStream in = new FileInputStream(f)) { p.load(in); }
        return p;
    }
    public static void main(String[] a) throws Exception {
        String K = "mail.SEND_ABORTED_SENDING_LIMIT", A = "mail.SEND_ABORTED_ADDRESS_FAILURE";
        Properties en = load(a[0] + "/ZMsg.properties"), fr = load(a[0] + "/ZMsg_fr.properties"), de = load(a[0] + "/ZMsg_de.properties");
        t("English: the text exists", en.getProperty(K) != null && en.getProperty(K).startsWith("Sending limit reached"));
        t("French: the text exists", fr.getProperty(K) != null && fr.getProperty(K).startsWith("Limite d\u2019envoi atteinte"));
        t("French: no-break space before the colon, like the neighbouring lines", fr.getProperty(K) != null && fr.getProperty(K).contains("atteinte\u00a0:"));
        t("French: accents read right (réessayez)", fr.getProperty(K) != null && fr.getProperty(K).contains("R\u00e9essayez"));
        t("another language (German): no text of its own, it falls back on English", de.getProperty(K) == null);
        t("the address-failure texts are unchanged", en.getProperty(A).equals("Could not send message due to invalid address(es)")
            && fr.getProperty(A).startsWith("Impossible d\u2019envoyer ce mail"));
        byte[] raw = java.nio.file.Files.readAllBytes(new File(a[0] + "/ZMsg_fr.properties").toPath());
        boolean ascii = true; for (byte b : raw) if (b < 0) ascii = false;
        t("the French file is still plain ASCII (accents escaped)", ascii);
        System.out.println("message-limite : " + (nb - ko) + " ok, " + ko + " ÉCHEC");
        System.exit(ko == 0 ? 0 : 1);
    }
}
JAVA
javac -nowarn -encoding UTF-8 -d "$T" "$T/Check.java" 2> "$T/javac.log" || { echo "ÉCHEC: le contrôle ne compile pas"; head -5 "$T/javac.log"; exit 1; }
java -cp "$T" Check "$T"
