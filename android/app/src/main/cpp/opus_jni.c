// Puente mínimo con libopus: el formato de sonido que recomienda WhatsApp.
#include <jni.h>
#include <stdlib.h>
#include <string.h>
#include "opus.h"

#define CUADRO 960   // 20 ms a 48 kHz
#define MAXIMO 1275

static void corto(unsigned char *p, int v) { p[0] = (unsigned char) v; p[1] = (unsigned char) (v >> 8); }

/** PCM mono a 48 kHz. Devuelve el retardo del códec y, detrás, cada paquete precedido de su tamaño (16 bits). */
JNIEXPORT jbyteArray JNICALL
Java_io_github_metlxero_stickers_Opus_codificar(JNIEnv *env, jclass type, jshortArray entrada, jint bits) {
    (void) type;
    int error = 0, retardo = 0;
    jsize total = (*env)->GetArrayLength(env, entrada);
    OpusEncoder *e = opus_encoder_create(48000, 1, OPUS_APPLICATION_AUDIO, &error);
    if (!e || error != OPUS_OK) return NULL;
    opus_encoder_ctl(e, OPUS_SET_BITRATE(bits));
    opus_encoder_ctl(e, OPUS_GET_LOOKAHEAD(&retardo));
    int paquetes = (total + retardo + CUADRO - 1) / CUADRO;
    unsigned char *salida = malloc(2 + (size_t) paquetes * (2 + MAXIMO));
    jbyteArray resultado = NULL;
    if (salida) {
        size_t n = 2;
        int i = 0;
        corto(salida, retardo);
        for (; i < paquetes; i++) {
            opus_int16 pcm[CUADRO];
            jsize desde = i * CUADRO, hay = total - desde;
            memset(pcm, 0, sizeof(pcm));
            if (hay > CUADRO) hay = CUADRO;
            if (hay > 0) (*env)->GetShortArrayRegion(env, entrada, desde, hay, pcm);
            int tam = opus_encode(e, pcm, CUADRO, salida + n + 2, MAXIMO);
            if (tam <= 0) break;
            corto(salida + n, tam);
            n += 2 + (size_t) tam;
        }
        if (i == paquetes) {
            resultado = (*env)->NewByteArray(env, (jsize) n);
            if (resultado) (*env)->SetByteArrayRegion(env, resultado, 0, (jsize) n, (const jbyte *) salida);
        }
        free(salida);
    }
    opus_encoder_destroy(e);
    return resultado;
}
