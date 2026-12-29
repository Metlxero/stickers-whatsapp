package io.github.metlxero.stickers;

import android.content.Context;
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
import java.util.List;

/**
 * Paquete guardado en el celular. WhatsApp no deja mezclar stickers fijos y animados,
 * así que hay uno de cada tipo y la app elige solo dónde va cada sticker.
 */
final class Paquete {
    static final int MINIMO = 3, MAXIMO = 30;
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

    private Paquete(Context c, String id) {
        this.id = id;
        carpeta = new File(c.getFilesDir(), "paquetes/" + id);
    }

    static synchronized Paquete abrir(Context c, String id) {
        if (!id.equals(ANIMADOS) && !id.equals(FIJOS)) throw new IllegalArgumentException("No existe ese paquete");
        Paquete p = new Paquete(c, id);
        File f = new File(p.carpeta, "paquete.json");
        if (!f.exists()) return p;
        try {
            JSONObject o = new JSONObject(new String(Files.readAllBytes(f.toPath()), StandardCharsets.UTF_8));
            p.version = o.getInt("version");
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

    boolean animado() { return id.equals(ANIMADOS); }
    String nombre() { return animado() ? "Mis stickers animados" : "Mis stickers"; }
    File archivo(String nombre) { return new File(carpeta, nombre); }

    /** Solo estos archivos se entregan a WhatsApp. */
    boolean contiene(String nombre) {
        if (nombre.equals(ICONO)) return !stickers.isEmpty();
        for (Sticker s : stickers) if (nombre.equals(s.imagen) || nombre.equals(s.sonido)) return true;
        return false;
    }

    static synchronized void anadir(Context c, String id, byte[] webp, File sonido, Bitmap icono) throws IOException {
        Paquete p = abrir(c, id);
        if (p.stickers.size() >= MAXIMO) throw new IOException("El paquete ya tiene 30 stickers. Borra alguno");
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
    }

    static synchronized void borrar(Context c, String id, String imagen) throws IOException {
        Paquete p = abrir(c, id);
        for (Sticker s : new ArrayList<>(p.stickers)) {
            if (!s.imagen.equals(imagen)) continue;
            p.stickers.remove(s);
            p.guardar();
            Files.deleteIfExists(p.archivo(s.imagen).toPath());
            if (s.sonido != null) Files.deleteIfExists(p.archivo(s.sonido).toPath());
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
            String texto = new JSONObject().put("version", version).put("stickers", a).toString();
            File nuevo = archivo("paquete.tmp");
            Files.write(nuevo.toPath(), texto.getBytes(StandardCharsets.UTF_8));
            Files.move(nuevo.toPath(), archivo("paquete.json").toPath(), StandardCopyOption.REPLACE_EXISTING);
        } catch (JSONException e) {
            throw new IOException(e);
        }
    }
}
