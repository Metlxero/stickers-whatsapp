// Puente mínimo con libwebp para crear WebP animados, que Android no sabe crear por sí solo.
#include <android/bitmap.h>
#include <jni.h>
#include <stdlib.h>
#include "webp/encode.h"
#include "webp/mux.h"

typedef struct {
    WebPAnimEncoder *encoder;
    WebPConfig config;
    int width, height;
} Animation;

JNIEXPORT jlong JNICALL
Java_io_github_metlxero_stickers_Webp_abrir(JNIEnv *env, jclass type, jint width, jint height, jint quality) {
    (void) env; (void) type;
    Animation *a = calloc(1, sizeof(Animation));
    WebPAnimEncoderOptions options;
    if (!a) return 0;
    a->width = width;
    a->height = height;
    if (!WebPAnimEncoderOptionsInit(&options) || !WebPConfigInit(&a->config)) { free(a); return 0; }
    options.anim_params.loop_count = 0;
    options.kmin = 9;
    options.kmax = 30;
    a->config.quality = (float) quality;
    a->config.method = 3;
    a->encoder = WebPAnimEncoderNew(width, height, &options);
    if (!a->encoder) { free(a); return 0; }
    return (jlong) (intptr_t) a;
}

JNIEXPORT jboolean JNICALL
Java_io_github_metlxero_stickers_Webp_cuadro(JNIEnv *env, jclass type, jlong handle, jobject bitmap, jint timestamp) {
    (void) type;
    Animation *a = (Animation *) (intptr_t) handle;
    AndroidBitmapInfo info;
    void *pixels = NULL;
    if (AndroidBitmap_getInfo(env, bitmap, &info) < 0 || info.format != ANDROID_BITMAP_FORMAT_RGBA_8888 ||
        (int) info.width != a->width || (int) info.height != a->height) return JNI_FALSE;
    if (AndroidBitmap_lockPixels(env, bitmap, &pixels) < 0) return JNI_FALSE;
    WebPPicture picture;
    int ok = WebPPictureInit(&picture);
    if (ok) {
        picture.use_argb = 1;
        picture.width = a->width;
        picture.height = a->height;
        ok = WebPPictureImportRGBA(&picture, pixels, (int) info.stride) &&
             WebPAnimEncoderAdd(a->encoder, &picture, timestamp, &a->config);
        WebPPictureFree(&picture);
    }
    AndroidBitmap_unlockPixels(env, bitmap);
    return ok ? JNI_TRUE : JNI_FALSE;
}

JNIEXPORT jbyteArray JNICALL
Java_io_github_metlxero_stickers_Webp_terminar(JNIEnv *env, jclass type, jlong handle, jint end) {
    (void) type;
    Animation *a = (Animation *) (intptr_t) handle;
    WebPData data;
    jbyteArray result = NULL;
    WebPDataInit(&data);
    if (WebPAnimEncoderAdd(a->encoder, NULL, end, NULL) && WebPAnimEncoderAssemble(a->encoder, &data)) {
        result = (*env)->NewByteArray(env, (jsize) data.size);
        if (result) (*env)->SetByteArrayRegion(env, result, 0, (jsize) data.size, (const jbyte *) data.bytes);
    }
    WebPDataClear(&data);
    return result;
}

JNIEXPORT void JNICALL
Java_io_github_metlxero_stickers_Webp_cerrar(JNIEnv *env, jclass type, jlong handle) {
    (void) env; (void) type;
    Animation *a = (Animation *) (intptr_t) handle;
    if (!a) return;
    WebPAnimEncoderDelete(a->encoder);
    free(a);
}
