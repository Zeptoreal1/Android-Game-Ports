#include "FramePacing.hpp"
#include "Config.hpp"
#include "Device.hpp"
#include "FrameStats.hpp"

#include <Geode/cocos/CCDirector.h>
#include <Geode/cocos/platform/android/jni/JniHelper.h>
#include <Geode/loader/Log.hpp>
#include <jni.h>
#include <sys/system_properties.h>
#include <cstdlib>
#include <utility>

using namespace geode::prelude;

namespace axiom {
    FramePacing& FramePacing::get() {
        static FramePacing p;
        return p;
    }

    static int sdkInt() {
        char value[PROP_VALUE_MAX] = {};
        if (__system_property_get("ro.build.version.sdk", value) <= 0) return 0;
        return std::atoi(value);
    }

    static bool clearException(JNIEnv* env, char const* step) {
        if (env->ExceptionCheck()) {
            env->ExceptionClear();
            log::warn("Axiom: JNI step failed: {}", step);
            return true;
        }
        return false;
    }

    static JNIEnv* currentEnv() {
        JNIEnv* e = nullptr;
        auto vm = JniHelper::getJavaVM();
        if (vm && vm->GetEnv(reinterpret_cast<void**>(&e), JNI_VERSION_1_6) == JNI_OK) return e;
        return nullptr;
    }

    // Returns a local reference to the game's GLSurfaceView, or null. GD's build doesn't
    // always have the static getInstance(), so fall back to the static field it returns,
    // finding the class through any static method cocos2d-x 2.2 defines on it.
    static jobject getSurfaceView(JNIEnv*& env) {
        static constexpr char const* kView = "org/cocos2dx/lib/Cocos2dxGLSurfaceView";
        JniMethodInfo t;
        if (JniHelper::getStaticMethodInfo(t, kView, "getInstance", "()Lorg/cocos2dx/lib/Cocos2dxGLSurfaceView;")) {
            env = t.env;
            jobject view = env->CallStaticObjectMethod(t.classID, t.methodID);
            env->DeleteLocalRef(t.classID);
            if (clearException(env, "getInstance")) return nullptr;
            return view;
        }
        if (auto e = currentEnv()) e->ExceptionClear();
        for (auto [name, sig] : {std::pair{"openIMEKeyboard", "()V"}, std::pair{"closeIMEKeyboard", "()V"},
                                 std::pair{"queueAccelerometer", "(FFFJ)V"}}) {
            JniMethodInfo m;
            if (!JniHelper::getStaticMethodInfo(m, kView, name, sig)) {
                if (auto e = currentEnv()) e->ExceptionClear();
                continue;
            }
            env = m.env;
            jfieldID field = env->GetStaticFieldID(m.classID, "mCocos2dxGLSurfaceView", "Lorg/cocos2dx/lib/Cocos2dxGLSurfaceView;");
            jobject view = nullptr;
            if (!clearException(env, "mCocos2dxGLSurfaceView lookup") && field) {
                view = env->GetStaticObjectField(m.classID, field);
                if (clearException(env, "mCocos2dxGLSurfaceView")) view = nullptr;
            }
            env->DeleteLocalRef(m.classID);
            if (view) return view;
            break;
        }
        static bool warned = false;
        if (!warned) {
            warned = true;
            log::warn("Axiom: game surface view not found, refresh rate detection and Surface.setFrameRate unavailable");
        }
        return nullptr;
    }

    bool FramePacing::detectRefresh() {
        JNIEnv* env = nullptr;
        jobject view = getSurfaceView(env);
        if (!view) return false;

        bool ok = false;
        jclass viewCls = env->GetObjectClass(view);
        jmethodID getDisplay = env->GetMethodID(viewCls, "getDisplay", "()Landroid/view/Display;");
        if (!clearException(env, "View.getDisplay lookup") && getDisplay) {
            jobject display = env->CallObjectMethod(view, getDisplay);
            if (!clearException(env, "View.getDisplay") && display) {
                jclass displayCls = env->GetObjectClass(display);
                jmethodID getRate = env->GetMethodID(displayCls, "getRefreshRate", "()F");
                if (!clearException(env, "getRefreshRate lookup") && getRate) {
                    m_current = env->CallFloatMethod(display, getRate);
                    clearException(env, "getRefreshRate");
                    m_max = m_current;
                    ok = m_current > 0;
                }
                // Display.getSupportedModes() is API 23+; GD requires newer than that.
                jmethodID getModes = env->GetMethodID(displayCls, "getSupportedModes", "()[Landroid/view/Display$Mode;");
                if (!clearException(env, "getSupportedModes lookup") && getModes) {
                    auto modes = static_cast<jobjectArray>(env->CallObjectMethod(display, getModes));
                    if (!clearException(env, "getSupportedModes") && modes) {
                        jsize n = env->GetArrayLength(modes);
                        for (jsize i = 0; i < n; i++) {
                            jobject mode = env->GetObjectArrayElement(modes, i);
                            if (!mode) continue;
                            jclass modeCls = env->GetObjectClass(mode);
                            jmethodID modeRate = env->GetMethodID(modeCls, "getRefreshRate", "()F");
                            if (!clearException(env, "Mode.getRefreshRate lookup") && modeRate) {
                                float r = env->CallFloatMethod(mode, modeRate);
                                if (!clearException(env, "Mode.getRefreshRate") && r > m_max) m_max = r;
                            }
                            env->DeleteLocalRef(modeCls);
                            env->DeleteLocalRef(mode);
                        }
                        env->DeleteLocalRef(modes);
                    }
                }
                env->DeleteLocalRef(displayCls);
                env->DeleteLocalRef(display);
            }
        }
        env->DeleteLocalRef(viewCls);
        env->DeleteLocalRef(view);
        if (ok) {
            Device::get().setDisplayRefresh(m_current, m_max);
            log::info("Axiom: display refresh {:.1f} Hz, highest supported {:.1f} Hz", m_current, m_max);
        }
        return ok;
    }

    bool FramePacing::setSurfaceFrameRate(float fps) {
        if (sdkInt() < 30) return false; // Surface.setFrameRate is Android 11+
        JNIEnv* env = nullptr;
        jobject view = getSurfaceView(env);
        if (!view) return false;
        bool ok = false;
        jclass viewCls = env->GetObjectClass(view);
        jmethodID getHolder = env->GetMethodID(viewCls, "getHolder", "()Landroid/view/SurfaceHolder;");
        if (!clearException(env, "getHolder lookup") && getHolder) {
            jobject holder = env->CallObjectMethod(view, getHolder);
            if (!clearException(env, "getHolder") && holder) {
                jclass holderCls = env->GetObjectClass(holder);
                jmethodID getSurface = env->GetMethodID(holderCls, "getSurface", "()Landroid/view/Surface;");
                if (!clearException(env, "getSurface lookup") && getSurface) {
                    jobject surface = env->CallObjectMethod(holder, getSurface);
                    if (!clearException(env, "getSurface") && surface) {
                        jclass surfaceCls = env->GetObjectClass(surface);
                        jmethodID setRate = env->GetMethodID(surfaceCls, "setFrameRate", "(FI)V");
                        if (!clearException(env, "setFrameRate lookup") && setRate) {
                            // 0 = FRAME_RATE_COMPATIBILITY_DEFAULT; 0 fps clears the request.
                            env->CallVoidMethod(surface, setRate, fps, jint(0));
                            ok = !clearException(env, "setFrameRate");
                        }
                        env->DeleteLocalRef(surfaceCls);
                        env->DeleteLocalRef(surface);
                    }
                }
                env->DeleteLocalRef(holderCls);
                env->DeleteLocalRef(holder);
            }
        }
        env->DeleteLocalRef(viewCls);
        env->DeleteLocalRef(view);
        return ok;
    }

    void FramePacing::apply(char const* reason) {
        auto director = CCDirector::sharedDirector();
        if (!director) return;
        if (!m_detected) m_detected = detectRefresh();

        if (!Config::get().pacingActive()) {
            if (m_changed) {
                director->setAnimationInterval(m_originalInterval);
                setSurfaceFrameRate(0.f);
                m_changed = false;
                log::info("Axiom: frame pacing off, restored interval {:.5f} s ({})", m_originalInterval, reason);
            }
            double interval = director->getAnimationInterval();
            m_targetFps = interval > 0 ? int(1.0 / interval + 0.5) : 60;
            if (m_current > 0 && m_targetFps > int(m_current + 0.5)) m_targetFps = int(m_current + 0.5);
            FrameStats::get().setTargetFrameMs(1000.0 / m_targetFps);
            return;
        }

        if (!m_changed) m_originalInterval = director->getAnimationInterval();

        int target = Config::get().frameRateTarget;
        if (target == 0) {
            // Unknown display rate: aim at 120. VSync still caps at the real refresh rate,
            // so this only removes the default 60 FPS cap.
            float best = m_max > 0 ? m_max : 120.f;
            if (best > 120.f) best = 120.f;
            target = best >= 59.f ? int(best + 0.5f) : 60;
        }
        m_targetFps = target;

        // Ask Android for a matching display mode first, then raise the renderer cap slightly
        // above the target so VSync paces frames instead of a sleep in the Java renderer.
        bool surfaceOk = setSurfaceFrameRate(float(target));
        director->setAnimationInterval(1.0 / (double(target) * 1.04));
        m_changed = true;
        FrameStats::get().setTargetFrameMs(1000.0 / target);
        log::info("Axiom: frame pacing target {} FPS (display {:.0f}/{:.0f} Hz, surface request {}) ({})",
            target, m_current, m_max, surfaceOk ? "sent" : "not available", reason);
    }
}
