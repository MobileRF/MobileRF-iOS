// SPDX-License-Identifier: GPL-2.0-or-later
#include <jni.h>
#include <stdlib.h>
#include <string.h>
#include "decoder_bridge.h"

JNIEXPORT jbyteArray JNICALL Java_org_mobilerf_Sensors_feed(
        JNIEnv *env, jobject self, jintArray state, jbyteArray packet, jboolean fsk) {
    if ((*env)->GetArrayLength(env, state) != MRF_WORDS) return NULL;
    jint *s = (*env)->GetIntArrayElements(env, state, NULL);
    if (!s) return NULL;
    jbyte *bytes = packet ? (*env)->GetByteArrayElements(env, packet, NULL) : NULL;
    char *lines = mrf_feed(s, (uint8_t *)bytes, packet ? (*env)->GetArrayLength(env, packet) : 0, fsk);
    if (bytes) (*env)->ReleaseByteArrayElements(env, packet, bytes, JNI_ABORT);
    (*env)->ReleaseIntArrayElements(env, state, s, 0);
    if (!lines) return NULL;
    jsize size = (jsize)strlen(lines);
    jbyteArray out = (*env)->NewByteArray(env, size);
    if (out) (*env)->SetByteArrayRegion(env, out, 0, size, (jbyte *)lines);
    free(lines);
    return out;
}
