// JNI glue of the lite app's online link (online GameShare, android/PLAN_online_gameshare.md phase 1): the same C files as the hosts (ldn_link.c, ldn_rendezvous.c,
// hle_sharelink.c, Monocypher) carry the share stream through the encrypted, hole-punched online link; Java reads / writes the normal framed protocol on the fd
#include <jni.h>
#include <string.h>
#include <stdlib.h>
#include <stdint.h>
#include "hle.h"
int dm_link_start(void); int dm_link_up(void); int share_link_open(int role);
// The game's virtual network is not here (no game): its link messages are dropped
void dm_ldn_link_recv(const uint8_t *p, size_t n) { (void)p; (void)n; }
void dm_ldn_link_up(void) { LOG("link up"); }
void dm_ldn_link_lost(void) { LOG("link lost"); }
JNIEXPORT jint JNICALL Java_com_orbitals_share_LinkNative_start(JNIEnv *env, jclass c, jobjectArray kv) {
    (void)c; jsize n = (*env)->GetArrayLength(env, kv);
    for (jsize i = 0; i < n; i++) { jstring s = (jstring)(*env)->GetObjectArrayElement(env, kv, i); const char *u = (*env)->GetStringUTFChars(env, s, NULL);
        const char *eq = strchr(u, '='); if (eq) { char k[128]; size_t kl = (size_t)(eq - u) < sizeof k - 1 ? (size_t)(eq - u) : sizeof k - 1; memcpy(k, u, kl); k[kl] = 0; setenv(k, eq + 1, 1); }
        (*env)->ReleaseStringUTFChars(env, s, u); (*env)->DeleteLocalRef(env, s); }
    return dm_link_start();
}
JNIEXPORT jboolean JNICALL Java_com_orbitals_share_LinkNative_up(JNIEnv *env, jclass c) { (void)env; (void)c; return dm_link_up() ? JNI_TRUE : JNI_FALSE; }
JNIEXPORT jint JNICALL Java_com_orbitals_share_LinkNative_open(JNIEnv *env, jclass c) { (void)env; (void)c; return share_link_open(0); }
// Friend codes (phase 3): this app's key file (created by Java: 32 random bytes) -> its friend code, as the hosts compute it (ldn_link.c)
#include "../third_party/monocypher/monocypher.h"
void dm_friend_fp(const uint8_t S[32], uint8_t fp[10]); void dm_friend_code(const uint8_t fp[10], char out[20]);
JNIEXPORT jstring JNICALL Java_com_orbitals_share_LinkNative_friendCode(JNIEnv *env, jclass c, jbyteArray key) {
    (void)c; if ((*env)->GetArrayLength(env, key) != 32) return NULL;
    uint8_t s[32], S[32], fp[10]; char out[20]; (*env)->GetByteArrayRegion(env, key, 0, 32, (jbyte *)s);
    crypto_x25519_public_key(S, s); crypto_wipe(s, 32); dm_friend_fp(S, fp); dm_friend_code(fp, out);
    return (*env)->NewStringUTF(env, out);
}
