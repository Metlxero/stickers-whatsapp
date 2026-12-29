package io.github.metlxero.stickers;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;

import android.content.Context;
import android.net.Uri;

import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;

import org.junit.Test;
import org.junit.runner.RunWith;

import java.io.File;

@RunWith(AndroidJUnit4.class)
public class EnlaceTest {
    @Test
    public void reconoceLosEnlacesDeTikTok() {
        assertEquals("https://vm.tiktok.com/ZMabc123/", Enlace.en("Mira esto https://vm.tiktok.com/ZMabc123/ en TikTok"));
        assertEquals("https://www.tiktok.com/@a.b/video/12?x=1", Enlace.en("http://www.tiktok.com/@a.b/video/12?x=1"));
        assertEquals("https://vt.tiktok.com/ZS1/", Enlace.en("vt.tiktok.com/ZS1/"));
        assertNull(Enlace.en("https://notiktok.com/video/1"));
        assertNull(Enlace.en("https://ejemplo.com/?u=https://www.tiktok.com/x"));
        assertNull(Enlace.en("hola"));
        assertNull(Enlace.en(null));
    }

    /** probar.sh sirve el video desde el equipo que ejecuta el emulador: así no depende de TikTok. */
    @Test
    public void ytDlpDescargaYElVideoSePuedeLeer() throws Exception {
        Context c = InstrumentationRegistry.getInstrumentation().getTargetContext();
        long antes = System.currentTimeMillis();
        File f = Enlace.descargar(c, "http://10.0.2.2:8123/prueba.mp4", t -> { });
        System.out.println("STICKER descarga: " + f.getName() + " " + f.length() + " bytes en "
                + (System.currentTimeMillis() - antes) + " ms");
        assertTrue(Conversor.duracion(c, Uri.fromFile(f)) > 11000);
        assertTrue(Sonido.tiene(c, Uri.fromFile(f)));
    }
}
