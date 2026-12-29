package io.github.metlxero.stickers;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.assertTrue;

import android.content.Context;
import android.content.res.AssetFileDescriptor;
import android.database.Cursor;
import android.graphics.Bitmap;
import android.graphics.ImageDecoder;
import android.graphics.RectF;
import android.graphics.drawable.AnimatedImageDrawable;
import android.graphics.drawable.Drawable;
import android.net.Uri;

import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;

import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;

import java.io.File;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.StandardCopyOption;
import java.util.List;

/** Usa prueba.mp4 (12 s, con sonido) y quieto.mp4 (4 s sin movimiento), creados por ffmpeg antes de compilar. */
@RunWith(AndroidJUnit4.class)
public class ConversionTest {
    private Context c;
    private Uri video;

    @Before
    public void preparar() throws Exception {
        c = InstrumentationRegistry.getInstrumentation().getTargetContext();
        video = copiar("prueba.mp4");
    }

    private Uri copiar(String nombre) throws Exception {
        File f = new File(c.getCacheDir(), nombre);
        try (InputStream in = InstrumentationRegistry.getInstrumentation().getContext().getAssets().open(nombre)) {
            Files.copy(in, f.toPath(), StandardCopyOption.REPLACE_EXISTING);
        }
        return Uri.fromFile(f);
    }

    private File sonido() throws Exception {
        File f = new File(c.getCacheDir(), "s.opus");
        Sonido.guardar(c, video, 1000, 10900, f);
        return f;
    }

    @Test
    public void elSonidoCumpleLosLimites() throws Exception {
        File f = sonido();
        int ms = Conversor.duracion(c, Uri.fromFile(f));
        assertTrue("dura " + ms, ms > 9700 && ms <= 10000);
        assertTrue("pesa " + f.length(), f.length() <= 256 * 1024);
        String datos = new String(Files.readAllBytes(f.toPath()), StandardCharsets.ISO_8859_1);
        assertTrue("no es Ogg Opus", datos.startsWith("OggS") && datos.startsWith("OpusHead", 28));
        assertTrue("no se vuelve a leer", Sonido.tiene(c, Uri.fromFile(f)));
    }

    @Test
    public void elPaqueteLlegaCompletoAlProveedor() throws Exception {
        for (Paquete.Sticker s : Paquete.abrir(c, Paquete.ANIMADOS).stickers) Paquete.borrar(c, Paquete.ANIMADOS, s.imagen);
        RectF recorte = new RectF(0, 0.2f, 1, 0.8f);
        long antes = System.currentTimeMillis();
        byte[] webp = Conversor.animado(c, video, 1000, 10900, recorte, n -> { });
        System.out.println("STICKER " + webp.length + " bytes en " + (System.currentTimeMillis() - antes) + " ms");
        assertTrue("pesa " + webp.length, webp.length <= Conversor.MAX_ANIMADO);
        Bitmap icono = Conversor.encuadrar(Conversor.cuadroEn(c, video, 0), recorte);
        for (int i = 0; i < 3; i++) {
            Paquete.anadir(c, Paquete.ANIMADOS, webp, sonido(), icono);
            Thread.sleep(5);
        }

        String raiz = "content://" + StickerProvider.AUTORIDAD;
        try (Cursor p = c.getContentResolver().query(Uri.parse(raiz + "/metadata/animados"), null, null, null, null)) {
            assertTrue(p.moveToFirst());
            assertEquals(1, p.getInt(p.getColumnIndexOrThrow("animated_sticker_pack")));
        }
        int filas = 0;
        try (Cursor s = c.getContentResolver().query(Uri.parse(raiz + "/stickers/animados"), null, null, null, null)) {
            while (s.moveToNext()) {
                filas++;
                for (String col : new String[]{"sticker_file_name", "sticker_sound_file_name"}) {
                    String nombre = s.getString(s.getColumnIndexOrThrow(col));
                    assertNotNull(nombre);
                    Uri u = Uri.parse(raiz + "/stickers_asset/animados/" + nombre);
                    try (AssetFileDescriptor a = c.getContentResolver().openAssetFileDescriptor(u, "r")) {
                        assertTrue(a.getLength() > 1000);
                    }
                }
            }
        }
        assertEquals(3, filas);
        Paquete p = Paquete.abrir(c, Paquete.ANIMADOS);
        Drawable d = ImageDecoder.decodeDrawable(ImageDecoder.createSource(p.archivo(p.stickers.get(0).imagen)));
        assertTrue("no se mueve", d instanceof AnimatedImageDrawable);
        assertEquals(512, d.getIntrinsicWidth());
        assertEquals(512, d.getIntrinsicHeight());
        assertTrue(p.archivo(Paquete.ICONO).length() <= 50 * 1024);
    }

    @Test
    public void laFotoFijaCabe() throws Exception {
        byte[] webp = Conversor.fijo(Conversor.encuadrar(Conversor.cuadroEn(c, video, 3000), new RectF(0, 0, 1, 1)));
        assertTrue(webp.length <= Conversor.MAX_FIJO);
    }

    @Test
    public void elVideoQuietoSigueSiendoAnimado() throws Exception {
        byte[] webp = Conversor.animado(c, copiar("quieto.mp4"), 0, 3900, new RectF(0, 0, 1, 1), n -> { });
        assertTrue("cuadros " + Webp.cuadros(webp), Webp.cuadros(webp) >= 2);
    }

    /** Leer de corrido debe dar las mismas imágenes que el método de Android, también en videos girados. */
    @Test
    public void leerDeCorridoDaLasMismasImagenes() throws Exception {
        for (String nombre : new String[]{"prueba.mp4", "girado.mp4"}) {
            Uri v = copiar(nombre);
            RectF recorte = new RectF(0.1f, 0.2f, 0.9f, 0.7f);
            List<Bitmap> rapidas = Fotogramas.leer(c, v, 1000, 2000, 4, recorte, n -> { });
            List<Bitmap> lentas = Conversor.unoAUno(c, v, 1000, 2000, 4, recorte, n -> { });
            for (int i = 0; i < 4; i++) {
                long suma = 0;
                for (int y = 0; y < 512; y += 4) {
                    for (int x = 0; x < 512; x += 4) {
                        int a = rapidas.get(i).getPixel(x, y), b = lentas.get(i).getPixel(x, y);
                        suma += Math.abs((a >> 16 & 255) - (b >> 16 & 255)) + Math.abs((a >> 8 & 255) - (b >> 8 & 255))
                                + Math.abs((a & 255) - (b & 255));
                    }
                }
                float diferencia = suma / (128f * 128 * 3);
                System.out.println("STICKER " + nombre + " imagen " + i + ": diferencia " + diferencia);
                assertTrue(nombre + " difiere " + diferencia, diferencia < 15);
            }
        }
    }

    /** El video suena sin pausa: en Android 9 se perdía el primer segundo. */
    @Test
    public void losSonidosCortosSalenEnteros() throws Exception {
        for (int[] t : new int[][]{{0, 500}, {0, 9900}, {200, 800}, {11000, 11900}}) {
            File f = new File(c.getCacheDir(), "corto.opus");
            Sonido.guardar(c, video, t[0], t[1], f);
            int ms = Conversor.duracion(c, Uri.fromFile(f));
            System.out.println("STICKER sonido " + t[0] + "-" + t[1] + ": " + ms + " ms");
            assertTrue(t[0] + "-" + t[1] + " dura " + ms, Math.abs(ms - (t[1] - t[0])) < 30);
            int[] hz = new int[1];
            short[] pcm = Sonido.decodificar(c, Uri.fromFile(f), 0, ms * 1000L, hz);
            int tramo = hz[0] / 20;
            // Se deja fuera el último tramo, donde puede acabar el sonido
            for (int i = 0; i + 2 * tramo <= pcm.length; i += tramo) {
                int pico = 0;
                for (int k = i; k < i + tramo; k++) pico = Math.max(pico, Math.abs((int) pcm[k]));
                assertTrue(t[0] + "-" + t[1] + " calla en " + i * 1000L / hz[0] + " ms: " + pico, pico > 2000);
            }
        }
    }
}
