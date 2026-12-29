package com.example.samplestickerapp;

import static org.junit.Assert.assertEquals;

import android.app.Instrumentation;
import android.content.Context;

import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;

import com.facebook.soloader.nativeloader.NativeLoader;
import com.facebook.soloader.nativeloader.SystemDelegate;

import org.junit.Test;
import org.junit.runner.RunWith;

import io.github.metlxero.stickers.Muestras;

/**
 * Pasa los paquetes de la app por el validador que publica WhatsApp. El resto de este
 * paquete lo descarga android.yml de github.com/WhatsApp/stickers.
 */
@RunWith(AndroidJUnit4.class)
public class ReglasDeWhatsAppTest {
    @Test
    public void elValidadorOficialAceptaLosDosPaquetes() throws Exception {
        Instrumentation i = InstrumentationRegistry.getInstrumentation();
        Context c = i.getTargetContext();
        NativeLoader.initIfUninitialized(new SystemDelegate());
        Muestras.llenar(c, i.getContext());
        assertEquals(2, StickerPackLoader.fetchStickerPacks(c).size());
        Muestras.llenarAntiguos(c, i.getContext());
        assertEquals(2, StickerPackLoader.fetchStickerPacks(c).size());
    }
}
