import com.zimbra.kabuki.tools.img.ImageMergerTask;

import java.io.File;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

import org.apache.tools.ant.DirectoryScanner;
import org.apache.tools.ant.Project;
import org.apache.tools.ant.types.DirSet;

/**
 * Bench: runs the image merger the way the "images" and "images-skins" targets of zm-web-client and zm-admin-console
 * build.xml do (same dirsets, same locale loop, same csspath and spacer path), on a web root given as argument, with
 * the order of every directory listing left to the file system, as in a build.
 *
 * Usage: BancImages <web root> <output root>. Writes <output root>/img and <output root>/skins/<skin>/img.
 */
public class BancImages {

    private static final String LOCALES = "?*_??,?*_??_??";
    private static final Pattern LOCALE = Pattern.compile("^.*/.*?_(.*)");

    public static void main(String[] args) throws Exception {
        File web = new File(args[0]);
        File out = new File(args[1]);
        Project project = new Project();
        project.init();
        String spacer = new File(web, "img/zimbra").getPath() + "/";

        // <antcall target='images-merge'> on ${img.dir}
        merge(project, new File(web, "img"), new File(out, "img"), "@AppContextPath@/img/", spacer);

        // <antcall target="images-skins">: one images-merge per skin, in the order of the dirset
        File skins = new File(web, "skins");
        if (skins.isDirectory()) {
            for (String skin : dirs(project, skins, "*", "_*")) {
                File img = new File(skins, skin + "/img");
                if (!img.isDirectory()) continue;
                merge(project, img, new File(out, "skins/" + skin + "/img"),
                      "@AppContextPath@/skins/" + skin + "/img/", spacer);
            }
        }
    }

    // The images-merge target: default locale, then one call per locale found, in the order of the dirset.
    private static void merge(Project project, File srcdir, File destdir, String csspath, String spacer) {
        destdir.mkdirs();
        task(project, srcdir, destdir, csspath, spacer, "images.css", "*", LOCALES);

        Set<String> locales = new LinkedHashSet<String>();
        for (String name : dirs(project, srcdir, LOCALES, null)) {
            Matcher m = LOCALE.matcher(new File(srcdir, name).getPath());
            if (m.matches()) locales.add(m.group(1));
        }
        for (String locale : locales) {
            if (new File(destdir, "images_" + locale + ".css").exists()) continue;
            task(project, srcdir, destdir, csspath, spacer, "images_" + locale + ".css", "?*_" + locale, null);
        }
    }

    private static void task(Project project, File srcdir, File destdir, String csspath, String spacer,
                             String cssfile, String includes, String excludes) {
        ImageMergerTask t = new ImageMergerTask();
        t.setProject(project);
        t.setDestDir(destdir);
        t.setCssFile(cssfile);
        t.setCssPath(csspath);
        t.setSpacerImagesPath(spacer);
        t.setJsFile("images.css.js");
        DirSet ds = t.createDirSet();
        ds.setDir(srcdir);
        ds.setIncludes(includes);
        if (excludes != null) ds.setExcludes(excludes);
        t.execute();
    }

    // What <pathconvert refid=dirset> gives: the included directories, in the scanner's order.
    private static List<String> dirs(Project project, File dir, String includes, String excludes) {
        DirSet ds = new DirSet();
        ds.setProject(project);
        ds.setDir(dir);
        ds.setIncludes(includes);
        if (excludes != null) ds.setExcludes(excludes);
        DirectoryScanner scanner = ds.getDirectoryScanner(project);
        List<String> names = new ArrayList<String>();
        for (String n : scanner.getIncludedDirectories()) {
            if (n.length() > 0) names.add(n);
        }
        return names;
    }
}
