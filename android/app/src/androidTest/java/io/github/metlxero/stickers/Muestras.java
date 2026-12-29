package io.github.metlxero.stickers;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.RectF;
import android.net.Uri;

import java.io.File;
import java.io.InputStream;
import java.nio.file.Files;
import java.nio.file.StandardCopyOption;

/** Llena los paquetes con stickers creados por la app. */
public final class Muestras {
    private Muestras() {}

    /** `pruebas` es el contexto de las pruebas, donde están los videos. */
    public static void llenar(Context c, Context pruebas) throws Exception {
        vaciar(c);
        Paquete gatos = Paquete.nuevo(c, "Gatos de casa", true);
        Uri video = Uri.fromFile(copiar(c, pruebas, "prueba.mp4"));
        RectF todo = new RectF(0, 0, 1, 1);
        Bitmap imagen = Conversor.encuadrar(Conversor.cuadroEn(c, video, 0), todo);
        byte[] animado = Conversor.animado(c, video, 1000, 10900, todo, n -> { });
        byte[] fijo = Conversor.fijo(imagen);
        for (int i = 0; i < 3; i++) {
            File largo = new File(c.getCacheDir(), "a.opus"), corto = new File(c.getCacheDir(), "b.opus");
            Sonido.guardar(c, video, 1000, 10900, largo);
            Sonido.guardar(c, video, 0, 500, corto);
            Paquete.anadir(c, Paquete.abrir(c, Paquete.ANIMADOS), animado, i == 2 ? null : largo, imagen);
            Paquete.anadir(c, Paquete.abrir(c, Paquete.FIJOS), fijo, i == 2 ? null : corto, imagen);
            Paquete.anadir(c, gatos, animado, null, imagen);
            Thread.sleep(5);
        }
    }

    /** Un sticker como los de la versión 1.0, con M4A, que después se convierte. */
    public static void llenarAntiguos(Context c, Context pruebas) throws Exception {
        llenar(c, pruebas);
        File m4a = copiar(c, pruebas, "antiguo.m4a");
        Paquete p = Paquete.abrir(c, Paquete.ANIMADOS);
        byte[] webp = Files.readAllBytes(p.archivo(p.stickers.get(0).imagen).toPath());
        Bitmap imagen = Bitmap.createBitmap(512, 512, Bitmap.Config.ARGB_8888);
        Paquete.anadir(c, Paquete.abrir(c, Paquete.ANIMADOS), webp, m4a, imagen);
        if (!Paquete.abrir(c, Paquete.ANIMADOS).tieneM4a()) throw new AssertionError("no se guardó el M4A");
        Paquete.pasarAOpus(c);
        p = Paquete.abrir(c, Paquete.ANIMADOS);
        Paquete.Sticker s = p.stickers.get(3);
        if (p.tieneM4a() || !p.archivo(s.sonido).exists()) throw new AssertionError("no se convirtió");
        int ms = Conversor.duracion(c, Uri.fromFile(p.archivo(s.sonido)));
        if (ms < 9500) throw new AssertionError("se cortó: " + ms);
    }

    private static void vaciar(Context c) throws Exception {
        for (Paquete p : Paquete.todos(c)) Paquete.borrarPaquete(c, p.id);
    }

    private static File copiar(Context c, Context pruebas, String nombre) throws Exception {
        File f = new File(c.getCacheDir(), nombre);
        try (InputStream in = pruebas.getAssets().open(nombre)) {
            Files.copy(in, f.toPath(), StandardCopyOption.REPLACE_EXISTING);
        }
        return f;
    }
}
