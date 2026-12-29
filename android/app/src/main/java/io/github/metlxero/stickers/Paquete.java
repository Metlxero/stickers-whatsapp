package io.github.metlxero.stickers;

import android.content.Context;
import android.content.SharedPreferences;
import android.graphics.Bitmap;
import android.net.Uri;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.StandardCopyOption;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;

/**
 * Paquete guardado en el celular, con el nombre que elija la persona.
 * WhatsApp no deja mezclar stickers fijos y animados: cada paquete es de un solo tipo.
 */
final class Paquete {
    static final int MINIMO = 3, MAXIMO = 30, LARGO_NOMBRE = 60;
    /** Los que ya creaba la app antes de poder ponerles nombre. Su id no cambia para que WhatsApp los reconozca. */
    static final String ANIMADOS = "animados", FIJOS = "fijos";
    static final String ICONO = "icono.png";

    static final class Sticker {
        final String imagen, sonido;   // sonido es null si no tiene
        Sticker(String imagen, String sonido) { this.imagen = imagen; this.sonido = sonido; }
    }

    final String id;
    final File carpeta;
    final List<Sticker> stickers = new ArrayList<>();
    int version = 1;
    private String nombre;
    private boolean animado;

    private Paquete(Context c, String id) {
        this.id = id;
        carpeta = new File(raiz(c), id);
        animado = id.equals(ANIMADOS);
        nombre = animado ? "Mis stickers animados" : "Mis stickers";
    }

    private static File raiz(Context c) { return new File(c.getFilesDir(), "paquetes"); }
    private boolean deSerie() { return id.equals(ANIMADOS) || id.equals(FIJOS); }

    /** Todavía no se guarda: eso pasa al añadirle el primer sticker. */
    static Paquete nuevo(Context c, String nombre, boolean animado) {
        Paquete p = new Paquete(c, "p" + System.currentTimeMillis());
        p.nombre = nombre;
        p.animado = animado;
        return p;
    }

    /** Los que tienen stickers: primero los de siempre y después los nuevos, en el orden en que se crearon. */
    static synchronized List<Paquete> todos(Context c) {
        List<String> ids = new ArrayList<>();
        String[] carpetas = raiz(c).list();
        if (carpetas != null) for (String id : carpetas) if (id.matches("p[0-9]+")) ids.add(id);
        Collections.sort(ids);
        ids.add(0, FIJOS);
        ids.add(0, ANIMADOS);
        List<Paquete> l = new ArrayList<>();
        for (String id : ids) {
            if (!new File(raiz(c), id + "/paquete.json").exists()) continue;
            Paquete p = abrir(c, id);
            if (!p.stickers.isEmpty()) l.add(p);
        }
        return l;
    }

    /** Donde puede ir un sticker de este tipo. */
    static List<Paquete> opciones(Context c, boolean animado) {
        List<Paquete> l = new ArrayList<>();
        for (Paquete p : todos(c)) if (p.animado == animado) l.add(p);
        if (l.isEmpty()) l.add(abrir(c, animado ? ANIMADOS : FIJOS));
        return l;
    }

    /** El último que se usó de este tipo. */
    static Paquete ultimo(Context c, boolean animado) {
        List<Paquete> l = opciones(c, animado);
        String id = ajustes(c).getString("ultimo-" + animado, "");
        for (Paquete p : l) if (p.id.equals(id)) return p;
        return l.get(0);
    }

    private static SharedPreferences ajustes(Context c) { return c.getSharedPreferences("paquetes", Context.MODE_PRIVATE); }

    /** Devuelve el nombre sin espacios de más, o explica por qué no vale. {@code menos} es el propio paquete al renombrar. */
    static String revisar(Context c, CharSequence escrito, boolean animado, String menos) throws IOException {
        String n = escrito.toString().trim().replaceAll("\\s+", " ");
        if (n.isEmpty()) throw new IOException("Escribe un nombre");
        if (n.length() > LARGO_NOMBRE) throw new IOException("El nombre es demasiado largo");
        for (Paquete p : todos(c)) {
            if (p.animado == animado && !p.id.equals(menos) && p.nombre.equalsIgnoreCase(n)) {
                throw new IOException("Ya tienes un paquete con ese nombre");
            }
        }
        return n;
    }

    static synchronized Paquete abrir(Context c, String id) {
        // El id también llega desde fuera de la app: solo valen estos, nunca una ruta
        if (!id.equals(ANIMADOS) && !id.equals(FIJOS) && !id.matches("p[0-9]+")) throw new IllegalArgumentException("No existe ese paquete");
        Paquete p = new Paquete(c, id);
        File f = new File(p.carpeta, "paquete.json");
        if (!f.exists()) return p;
        try {
            JSONObject o = new JSONObject(new String(Files.readAllBytes(f.toPath()), StandardCharsets.UTF_8));
            p.version = o.getInt("version");
            p.nombre = o.optString("nombre", p.nombre);   // hasta la versión 1.5 no se guardaban
            p.animado = o.optBoolean("animado", p.animado);
            JSONArray a = o.getJSONArray("stickers");
            for (int i = 0; i < a.length(); i++) {
                JSONObject s = a.getJSONObject(i);
                p.stickers.add(new Sticker(s.getString("imagen"), s.isNull("sonido") ? null : s.getString("sonido")));
            }
        } catch (IOException | JSONException e) {
            throw new IllegalStateException("No se pudo leer el paquete", e);
        }
        return p;
    }

    boolean animado() { return animado; }
    String nombre() { return nombre; }
    File archivo(String nombre) { return new File(carpeta, nombre); }

    /** Solo estos archivos se entregan a WhatsApp. */
    boolean contiene(String nombre) {
        if (nombre.equals(ICONO)) return !stickers.isEmpty();
        for (Sticker s : stickers) if (nombre.equals(s.imagen) || nombre.equals(s.sonido)) return true;
        return false;
    }

    static synchronized void anadir(Context c, Paquete destino, byte[] webp, File sonido, Bitmap icono) throws IOException {
        Paquete p = abrir(c, destino.id);
        if (p.stickers.isEmpty()) {
            p.nombre = destino.nombre;
            p.animado = destino.animado;
        }
        if (p.stickers.size() >= MAXIMO) throw new IOException("Ese paquete ya tiene 30 stickers. Elige otro o crea uno nuevo");
        Files.createDirectories(p.carpeta.toPath());
        String base = "s" + System.currentTimeMillis();
        Files.write(p.archivo(base + ".webp").toPath(), webp);
        String nombre = sonido == null ? null : base + sonido.getName().substring(sonido.getName().lastIndexOf('.'));
        if (sonido != null) Files.move(sonido.toPath(), p.archivo(nombre).toPath(), StandardCopyOption.REPLACE_EXISTING);
        if (p.stickers.isEmpty()) {
            ByteArrayOutputStream s = new ByteArrayOutputStream();
            Bitmap.createScaledBitmap(icono, 96, 96, true).compress(Bitmap.CompressFormat.PNG, 100, s);
            Files.write(p.archivo(ICONO).toPath(), s.toByteArray());
        }
        p.stickers.add(new Sticker(base + ".webp", nombre));
        p.guardar();
        ajustes(c).edit().putString("ultimo-" + p.animado, p.id).apply();
    }

    static synchronized void renombrar(Context c, String id, CharSequence escrito) throws IOException {
        Paquete p = abrir(c, id);
        if (p.stickers.isEmpty()) return;
        p.nombre = revisar(c, escrito, p.animado, id);
        p.guardar();
    }

    static synchronized void borrarPaquete(Context c, String id) throws IOException {
        Paquete p = abrir(c, id);
        List<Sticker> antes = new ArrayList<>(p.stickers);
        p.stickers.clear();
        p.nombre = new Paquete(c, id).nombre;
        if (p.carpeta.exists()) p.guardar();
        for (Sticker s : antes) p.quitarArchivos(s);
        // Los de siempre conservan su número de versión, por si se vuelven a llenar y WhatsApp ya los tenía
        if (p.deSerie()) return;
        File[] resto = p.carpeta.listFiles();
        if (resto != null) for (File f : resto) Files.deleteIfExists(f.toPath());
        Files.deleteIfExists(p.carpeta.toPath());
    }

    private void quitarArchivos(Sticker s) throws IOException {
        Files.deleteIfExists(archivo(s.imagen).toPath());
        if (s.sonido != null) Files.deleteIfExists(archivo(s.sonido).toPath());
    }

    static synchronized void borrar(Context c, String id, String imagen) throws IOException {
        Paquete p = abrir(c, id);
        for (Sticker s : new ArrayList<>(p.stickers)) {
            if (!s.imagen.equals(imagen)) continue;
            if (p.stickers.size() == 1) { borrarPaquete(c, id); return; }
            p.stickers.remove(s);
            p.guardar();
            p.quitarArchivos(s);
        }
    }

    boolean tieneM4a() {
        for (Sticker s : stickers) if (s.sonido != null && s.sonido.endsWith(".m4a")) return true;
        return false;
    }

    /** Las versiones 1.0 y 1.1 guardaban M4A, que WhatsApp rechaza. Tarda: hay que llamarlo fuera de la pantalla. */
    static void pasarAOpus(Context c) throws IOException {
        File nuevo = new File(c.getCacheDir(), "convertido.opus");
        for (String id : new String[]{ANIMADOS, FIJOS}) {
            Paquete p = abrir(c, id);
            for (Sticker s : p.stickers) {
                if (s.sonido == null || !s.sonido.endsWith(".m4a")) continue;
                Sonido.guardar(c, Uri.fromFile(p.archivo(s.sonido)), 0, Conversor.MAX_MS, nuevo);
                cambiarSonido(c, id, s.imagen, nuevo);
            }
        }
    }

    private static synchronized void cambiarSonido(Context c, String id, String imagen, File sonido) throws IOException {
        Paquete p = abrir(c, id);
        for (int i = 0; i < p.stickers.size(); i++) {
            Sticker s = p.stickers.get(i);
            if (!s.imagen.equals(imagen)) continue;
            String nombre = imagen.replace(".webp", ".opus");
            Files.move(sonido.toPath(), p.archivo(nombre).toPath(), StandardCopyOption.REPLACE_EXISTING);
            p.stickers.set(i, new Sticker(imagen, nombre));
            p.guardar();
            Files.deleteIfExists(p.archivo(s.sonido).toPath());
        }
    }

    private void guardar() throws IOException {
        version++;   // así WhatsApp sabe que hay cambios
        try {
            JSONArray a = new JSONArray();
            for (Sticker s : stickers) {
                a.put(new JSONObject().put("imagen", s.imagen).put("sonido", s.sonido == null ? JSONObject.NULL : s.sonido));
            }
            String texto = new JSONObject().put("version", version).put("nombre", nombre).put("animado", animado).put("stickers", a).toString();
            File nuevo = archivo("paquete.tmp");
            Files.write(nuevo.toPath(), texto.getBytes(StandardCharsets.UTF_8));
            Files.move(nuevo.toPath(), archivo("paquete.json").toPath(), StandardCopyOption.REPLACE_EXISTING);
        } catch (JSONException e) {
            throw new IOException(e);
        }
    }
}
