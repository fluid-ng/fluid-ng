import java.awt.image.BufferedImage;
import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.Arrays;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.TreeSet;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

import javax.imageio.ImageIO;

/**
 * Bench, read-only: what a page shows for every selector of a sprite CSS file, in two builds. For each selector, the
 * rule that wins (the last one), then the pixels it shows: the (width x height) block at the rule's offset in its
 * image, or the whole image when the rule gives no size (tiled images). Two builds render alike when every selector
 * shows the same pixels with the same CSS layout and size.
 *
 * Usage: Rendu <css path, relative to the web root> <root A>[:<fallback A>] <root B>[:<fallback B>]
 * An image URL is looked up in the root, then in the fallback (the source web root, for images the merger only
 * references, without copying them). Exit code 1 if anything differs.
 */
public class Rendu {

    private static final Pattern RULE = Pattern.compile("([^{}]+)\\{([^}]*)\\}");
    private static final Pattern BG = Pattern.compile(
        "background:url\\('@AppContextPath@/([^'?]+)[^']*'\\) (-?\\d+)px (-?\\d+)px ([a-z-]+);");
    private static final Pattern SIZE = Pattern.compile("width:(\\d+)px !important;height:(\\d+)px !important;");

    static final class Rule {
        String url, layout;
        int x, y, w = -1, h = -1;
        String text;
    }

    public static void main(String[] args) throws Exception {
        String css = args[0];
        String[] a = args[1].split(":"), b = args[2].split(":");
        Map<String, Rule> ra = rules(find(css, a)), rb = rules(find(css, b));
        TreeSet<String> all = new TreeSet<String>(ra.keySet());
        all.addAll(rb.keySet());
        int same = 0, diff = 0;
        Map<String, BufferedImage> cache = new HashMap<String, BufferedImage>();
        for (String sel : all) {
            Rule x = ra.get(sel), y = rb.get(sel);
            String why = null;
            if (x == null || y == null) why = "absent d'un côté";
            else if (!x.layout.equals(y.layout) || x.w != y.w || x.h != y.h) why = "disposition ou taille différente";
            else if (!Arrays.equals(pixels(x, a, cache), pixels(y, b, cache))) why = "pixels différents";
            if (why == null) { same++; continue; }
            diff++;
            if (diff <= 20) {
                System.out.println("   " + sel + " : " + why + " | " + (x == null ? "-" : x.text)
                                   + " | " + (y == null ? "-" : y.text));
            }
        }
        System.out.println(css + " : " + all.size() + " sélecteurs, " + same + " au même rendu, " + diff + " différents");
        System.exit(diff == 0 ? 0 : 1);
    }

    private static File find(String rel, String[] roots) {
        for (String r : roots) {
            File f = new File(r, rel);
            if (f.isFile()) return f;
        }
        throw new IllegalArgumentException("introuvable : " + rel + " dans " + Arrays.toString(roots));
    }

    private static Map<String, Rule> rules(File css) throws Exception {
        String text = new String(Files.readAllBytes(css.toPath()), StandardCharsets.UTF_8);
        Map<String, Rule> map = new LinkedHashMap<String, Rule>();
        Matcher m = RULE.matcher(text);
        while (m.find()) {
            Matcher bg = BG.matcher(m.group(2));
            if (!bg.find()) throw new IllegalArgumentException("règle inattendue : " + m.group(0));
            Rule r = new Rule();
            r.url = bg.group(1);
            r.x = -Integer.parseInt(bg.group(2));
            r.y = -Integer.parseInt(bg.group(3));
            r.layout = bg.group(4);
            Matcher s = SIZE.matcher(m.group(2));
            if (s.find()) { r.w = Integer.parseInt(s.group(1)); r.h = Integer.parseInt(s.group(2)); }
            r.text = m.group(0).trim();
            for (String sel : m.group(1).split(",")) map.put(sel.trim(), r); // the last rule wins
        }
        return map;
    }

    private static int[] pixels(Rule r, String[] roots, Map<String, BufferedImage> cache) throws Exception {
        File f = find(r.url, roots);
        BufferedImage img = cache.get(f.getPath());
        if (img == null) {
            img = ImageIO.read(f);
            if (img == null) throw new IllegalArgumentException("image illisible : " + f);
            cache.put(f.getPath(), img);
        }
        int w = r.w >= 0 ? r.w : img.getWidth() - r.x, h = r.h >= 0 ? r.h : img.getHeight() - r.y;
        if (r.x + w > img.getWidth() || r.y + h > img.getHeight()) return new int[] { -1, r.x, r.y, w, h };
        int[] px = img.getRGB(r.x, r.y, w, h, null, 0, w);
        // A fully transparent pixel shows nothing, whatever its colour channels hold.
        for (int i = 0; i < px.length; i++) if ((px[i] >>> 24) == 0) px[i] = 0;
        return px;
    }
}
