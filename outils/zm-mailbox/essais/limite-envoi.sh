#!/bin/bash
# Essay of zm-mailbox 0088: an SMTP refusal that carries the sending-limit text of the server's policy service
# ("Account sending limit reached", "Domain sending limit reached") has its own code, mail.SEND_ABORTED_SENDING_LIMIT. Any
# other refusal keeps its code. The real MailServiceException of the tree is compiled against the classes of a build of the same
# series, and the real JavaMail (SMTPAddressFailedException) builds the chain a refused RCPT gives.
#   outils/zm-mailbox/essais/limite-envoi.sh <zm-mailbox git tree> <build dir: the one that holds zm-mailbox and zm-zcs-lib> [revision, default HEAD]
# Needs javac 8 (the build container has it). Red on the series without 0088 (HEAD~1: isSendingLimit missing), green with it.
set -u
Z=$(cd "${1:?zm-mailbox tree}" && pwd); B=$(cd "${2:?build dir}" && pwd); REV=${3:-HEAD}
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
P=store/src/java/com/zimbra/cs/mailbox/MailServiceException.java
mkdir -p "$T/src/com/zimbra/cs/mailbox" "$T/out" "$T/t"
git -C "$Z" show "$REV:$P" > "$T/src/com/zimbra/cs/mailbox/MailServiceException.java" || { echo "ÉCHEC: MailServiceException absent de $REV"; exit 1; }
CP="$B/zm-mailbox/store/build/classes:$B/zm-mailbox/common/build/dist/zm-common.jar:$(ls "$B"/zm-zcs-lib/build/dist/*.jar | tr '\n' ':')"
javac -nowarn -encoding UTF-8 -cp "$CP" -d "$T/out" "$T/src/com/zimbra/cs/mailbox/MailServiceException.java" 2> "$T/javac.log" \
  || { echo "ÉCHEC: MailServiceException ne compile pas"; head -5 "$T/javac.log"; exit 1; }
cat > "$T/t/Check.java" <<'JAVA'
import java.lang.reflect.Method;
import javax.mail.Address;
import javax.mail.SendFailedException;
import javax.mail.internet.InternetAddress;
import com.sun.mail.smtp.SMTPAddressFailedException;
import com.zimbra.cs.mailbox.MailServiceException;

public class Check {
    static int nb = 0, ko = 0;
    static void t(String name, boolean ok) { nb++; if (!ok) ko++; System.out.println((ok ? "ok    " : "ÉCHEC ") + name); }

    static Exception refused(int rc, String text) throws Exception {
        InternetAddress a = new InternetAddress("b@example.net");
        SMTPAddressFailedException next = new SMTPAddressFailedException(a, "RCPT TO:<b@example.net>", rc, rc + " " + text);
        return new SendFailedException("Invalid Addresses", next, null, null, new Address[] { a });
    }

    public static void main(String[] args) throws Exception {
        Method m;
        try { m = MailServiceException.class.getMethod("isSendingLimit", Throwable.class); }
        catch (NoSuchMethodException e) { t("isSendingLimit exists (the series has 0088)", false); System.out.println("limite-envoi : 0 ok, 1 ÉCHEC"); System.exit(1); return; }
        t("450 \"Account sending limit reached\": a sending limit", (Boolean) m.invoke(null, refused(450, "4.7.1 Account sending limit reached")));
        t("450 \"Domain sending limit reached\": a sending limit", (Boolean) m.invoke(null, refused(450, "4.7.1 Domain sending limit reached")));
        t("the text in another case: a sending limit", (Boolean) m.invoke(null, refused(450, "4.7.1 ACCOUNT SENDING LIMIT REACHED")));
        t("chained by getCause only: a sending limit", (Boolean) m.invoke(null, new RuntimeException("wrapper", new Exception("450 Account sending limit reached"))));
        t("550 \"User unknown\": not a sending limit", !(Boolean) m.invoke(null, refused(550, "5.1.1 <b@example.net>: Recipient address rejected: User unknown")));
        t("another 450 (greylisting): not a sending limit", !(Boolean) m.invoke(null, refused(450, "4.2.0 Try again later")));
        t("no message, no cause: not a sending limit", !(Boolean) m.invoke(null, new Exception()));
        t("null: not a sending limit", !(Boolean) m.invoke(null, new Object[] { null }));
        Address[] inv = { new InternetAddress("b@example.net") };
        Address[] uns = { new InternetAddress("c@example.net") };
        Method f = MailServiceException.class.getMethod("SEND_ABORTED_SENDING_LIMIT", String.class, Exception.class, Address[].class, Address[].class);
        MailServiceException e = (MailServiceException) f.invoke(null, "limit", refused(450, "Account sending limit reached"), inv, uns);
        t("code of the new error: mail.SEND_ABORTED_SENDING_LIMIT", "mail.SEND_ABORTED_SENDING_LIMIT".equals(e.getCode()));
        t("it carries the invalid and the unsent addresses (2 arguments)", e.getArgs() != null && e.getArgs().size() == 2);
        t("the address-failure code is unchanged", "mail.SEND_ABORTED_ADDRESS_FAILURE".equals(MailServiceException.SEND_ABORTED_ADDRESS_FAILURE("x", new Exception(), inv, uns).getCode()));
        System.out.println("limite-envoi : " + (nb - ko) + " ok, " + ko + " ÉCHEC");
        System.exit(ko == 0 ? 0 : 1);
    }
}
JAVA
javac -nowarn -encoding UTF-8 -cp "$T/out:$CP" -d "$T/t" "$T/t/Check.java" 2> "$T/javac2.log" || { echo "ÉCHEC: le contrôle ne compile pas"; head -5 "$T/javac2.log"; exit 1; }
java -cp "$T/t:$T/out:$CP" Check
