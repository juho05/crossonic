/*
 * Copyright 2024-2026 Julian Hofmann (+ Crossonic contributors).
 *
 * This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/.
 */

package org.crossonic.app;

import android.app.Activity;
import android.content.ComponentName;
import android.content.Context;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.os.SystemClock;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.core.content.ContextCompat;
import androidx.media3.common.Player;
import androidx.media3.session.MediaController;
import androidx.media3.session.SessionToken;
import com.google.common.util.concurrent.ListenableFuture;
import com.google.common.util.concurrent.MoreExecutors;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import kotlin.Unit;
import org.unifiedpush.android.connector.UnifiedPush;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.LinkedList;
import java.util.List;
import java.util.Map;

public class RemoteControlBridge {
    public static final String INSTANCE = "crossonic_remote";

    private static final String MESSAGE_FOR_DISTRIBUTOR = "Crossonic remote control";
    private static final long WAKE_LOCK_TIMEOUT_MS = 30_000;
    private static final long HOLD_FOREGROUND_WAIT_MS = 5_000;
    private static final long HOLD_FOREGROUND_POLL_MS = 100;

    private static final Handler mainHandler = new Handler(Looper.getMainLooper());

    private static Context appContext;

    private static boolean dartReady = false;
    private static final List<Map.Entry<String, Object>> pendingEvents = new LinkedList<>();

    private static PowerManager.WakeLock wakeLock;

    private static ListenableFuture<MediaController> controllerFuture;
    private static int lastPlayWhenReadyChangeReason = -1;

    public static void init(Context context) {
        appContext = context.getApplicationContext();
        FlutterIntegration.setMethodCallback("remote.ready", RemoteControlBridge::handleReady);
        FlutterIntegration.setMethodCallback("remote.register", RemoteControlBridge::handleRegister);
        FlutterIntegration.setMethodCallback("remote.unregister", RemoteControlBridge::handleUnregister);
        FlutterIntegration.setMethodCallback("remote.getDistributors", RemoteControlBridge::handleGetDistributors);
        FlutterIntegration.setMethodCallback("remote.getDistributor", RemoteControlBridge::handleGetDistributor);
        FlutterIntegration.setMethodCallback("remote.saveDistributor", RemoteControlBridge::handleSaveDistributor);
        FlutterIntegration.setMethodCallback("remote.playbackCapability", RemoteControlBridge::handlePlaybackCapability);
        FlutterIntegration.setMethodCallback("remote.connectPlaybackService", RemoteControlBridge::handleConnectPlaybackService);
        FlutterIntegration.setMethodCallback("remote.disconnectPlaybackService", RemoteControlBridge::handleDisconnectPlaybackService);
        FlutterIntegration.setMethodCallback("remote.checkPlayback", RemoteControlBridge::handleCheckPlayback);
        FlutterIntegration.setMethodCallback("remote.holdForeground", RemoteControlBridge::handleHoldForeground);
        FlutterIntegration.setMethodCallback("remote.playMuted", RemoteControlBridge::handlePlayMuted);
        FlutterIntegration.setMethodCallback("remote.releaseWakeLock", RemoteControlBridge::handleReleaseWakeLock);
    }

    // Only registered while MainActivity is started because the connector needs an activity.
    public static void registerActivityHandlers(Activity activity) {
        FlutterIntegration.setMethodCallback("remote.useDefaultDistributor", (call, result) -> {
            try {
                UnifiedPush.tryUseCurrentOrDefaultDistributor(activity, success -> {
                    CLog.info("RemoteControlBridge.useDefaultDistributor", "Result: " + success, null);
                    result.success(success);
                    return Unit.INSTANCE;
                });
            } catch (Exception e) {
                CLog.error("RemoteControlBridge.useDefaultDistributor", "Failed to use default distributor", e);
                result.error("DISTRIBUTOR", e.getMessage(), null);
            }
        });
    }

    public static void unregisterActivityHandlers() {
        FlutterIntegration.removeMethodCallback("remote.useDefaultDistributor");
    }

    // Events are held back until Dart has registered its handlers, the engine channel buffer only keeps one message.
    public static synchronized void dispatch(String method, @Nullable Object arguments) {
        if (!dartReady) {
            CLog.debug("RemoteControlBridge.dispatch", "Dart not ready yet, queueing " + method, null);
            pendingEvents.add(new HashMap.SimpleEntry<>(method, arguments));
            return;
        }
        invoke(method, arguments);
    }

    private static void invoke(String method, @Nullable Object arguments) {
        final var future = FlutterIntegration.invokeMethod(method, arguments);
        future.addListener(() -> {
            try {
                future.get();
            } catch (Exception e) {
                CLog.error("RemoteControlBridge.invoke", "Dart failed to handle " + method, e);
            }
        }, MoreExecutors.directExecutor());
    }

    public static synchronized void acquireWakeLock(Context context) {
        if (wakeLock == null) {
            final PowerManager pm = (PowerManager) context.getApplicationContext().getSystemService(Context.POWER_SERVICE);
            wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "crossonic:remote_control");
            wakeLock.setReferenceCounted(false);
        }
        wakeLock.acquire(WAKE_LOCK_TIMEOUT_MS);
    }

    private static synchronized void releaseWakeLock() {
        if (wakeLock != null && wakeLock.isHeld()) {
            wakeLock.release();
            CLog.trace("RemoteControlBridge.releaseWakeLock", "Released wake lock", null);
        }
    }

    public static boolean hardeningApplies() {
        return Build.VERSION.SDK_INT >= 37 && appContext.getApplicationInfo().targetSdkVersion >= 37;
    }

    private static synchronized void handleReady(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        dartReady = true;
        CLog.debug("RemoteControlBridge.handleReady", "Dart is ready, flushing " + pendingEvents.size() + " events", null);
        result.success(null);
        for (var e : pendingEvents) {
            invoke(e.getKey(), e.getValue());
        }
        pendingEvents.clear();
    }

    private static void handleRegister(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        final String vapid = call.argument("vapid");
        if (UnifiedPush.getSavedDistributor(appContext) == null) {
            result.error("NO_DISTRIBUTOR", "no distributor selected", null);
            return;
        }
        try {
            UnifiedPush.register(appContext, INSTANCE, MESSAGE_FOR_DISTRIBUTOR, vapid);
            CLog.info("RemoteControlBridge.handleRegister", "Sent registration request", null);
            result.success(null);
        } catch (Exception e) {
            CLog.error("RemoteControlBridge.handleRegister", "Failed to register", e);
            result.error("REGISTER", e.getClass().getSimpleName() + ": " + e.getMessage(), null);
        }
    }

    private static void handleUnregister(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        try {
            UnifiedPush.unregister(appContext, INSTANCE);
            CLog.info("RemoteControlBridge.handleUnregister", "Unregistered", null);
            result.success(null);
        } catch (Exception e) {
            CLog.error("RemoteControlBridge.handleUnregister", "Failed to unregister", e);
            result.error("UNREGISTER", e.getMessage(), null);
        }
    }

    private static void handleGetDistributors(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        final PackageManager pm = appContext.getPackageManager();
        final List<Map<String, Object>> distributors = new ArrayList<>();
        for (String pkg : UnifiedPush.getDistributors(appContext)) {
            if (pkg.equals(appContext.getPackageName())) continue;
            String name = pkg;
            try {
                final ApplicationInfo info = pm.getApplicationInfo(pkg, 0);
                name = pm.getApplicationLabel(info).toString();
            } catch (PackageManager.NameNotFoundException ignored) {
            }
            final Map<String, Object> d = new HashMap<>();
            d.put("package", pkg);
            d.put("name", name);
            distributors.add(d);
        }
        result.success(distributors);
    }

    private static void handleGetDistributor(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        result.success(UnifiedPush.getSavedDistributor(appContext));
    }

    private static void handleSaveDistributor(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        final String pkg = call.argument("package");
        if (pkg == null) {
            result.error("ARGUMENT", "package missing", null);
            return;
        }
        UnifiedPush.saveDistributor(appContext, pkg);
        CLog.info("RemoteControlBridge.handleSaveDistributor", "Saved distributor " + pkg, null);
        result.success(null);
    }

    private static void handlePlaybackCapability(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        final Map<String, Object> capability = new HashMap<>();
        capability.put("sdk", Build.VERSION.SDK_INT);
        capability.put("targetSdk", appContext.getApplicationInfo().targetSdkVersion);
        capability.put("hardeningApplies", hardeningApplies());
        capability.put("playbackServiceForeground", PlaybackService.isForeground());
        result.success(capability);
    }

    // Binds the playback service like MainActivity does, so the player exists when started without UI.
    // The binding is released after each command, afterwards the service only lives on if it runs in the foreground.
    private static void handleConnectPlaybackService(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        if (controllerFuture == null) {
            CLog.debug("RemoteControlBridge.handleConnectPlaybackService", "Connecting to playback service", null);
            lastPlayWhenReadyChangeReason = -1;
            final SessionToken token = new SessionToken(appContext, new ComponentName(appContext, PlaybackService.class));
            controllerFuture = new MediaController.Builder(appContext, token)
                    .setListener(new MediaController.Listener() {
                        @Override
                        public void onDisconnected(@NonNull MediaController controller) {
                            CLog.debug("RemoteControlBridge.onDisconnected", "Playback service disconnected", null);
                            if (connectedControllerIs(controller)) {
                                controllerFuture = null;
                            }
                        }
                    })
                    .buildAsync();
            final var future = controllerFuture;
            future.addListener(() -> {
                try {
                    future.get().addListener(new Player.Listener() {
                        @Override
                        public void onPlayWhenReadyChanged(boolean playWhenReady, int reason) {
                            lastPlayWhenReadyChangeReason = reason;
                        }
                    });
                } catch (Exception ignored) {
                }
            }, MoreExecutors.directExecutor());
        }
        final var future = controllerFuture;
        future.addListener(() -> {
            try {
                future.get();
                result.success(null);
            } catch (Exception e) {
                CLog.error("RemoteControlBridge.handleConnectPlaybackService", "Failed to connect to playback service", e);
                if (controllerFuture == future) {
                    controllerFuture = null;
                }
                result.error("CONNECT", e.getMessage(), null);
            }
        }, ContextCompat.getMainExecutor(appContext));
    }

    private static void handleCheckPlayback(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        final boolean stopIfSuppressed = Boolean.TRUE.equals(call.argument("stopIfSuppressed"));
        final MediaController controller = connectedController();
        if (controller == null) {
            result.error("NOT_CONNECTED", "playback service not connected", null);
            return;
        }
        final boolean playWhenReady = controller.getPlayWhenReady();
        final int state = controller.getPlaybackState();
        final boolean isPlaying = controller.isPlaying();
        final int suppressionReason = controller.getPlaybackSuppressionReason();
        final boolean focusDenied = !playWhenReady && lastPlayWhenReadyChangeReason == Player.PLAY_WHEN_READY_CHANGE_REASON_AUDIO_FOCUS_LOSS;
        final boolean suppressed = playWhenReady && state == Player.STATE_READY && !isPlaying;
        CLog.info("RemoteControlBridge.handleCheckPlayback", "playWhenReady: " + playWhenReady + ", state: " + state + ", isPlaying: " + isPlaying
                + ", suppressionReason: " + suppressionReason + ", focusDenied: " + focusDenied + ", hardening: " + hardeningApplies(), null);
        boolean stopped = false;
        if (suppressed && stopIfSuppressed) {
            CLog.warn("RemoteControlBridge.handleCheckPlayback", "Playback is suppressed, pausing to avoid a silent playing state", null);
            controller.setPlayWhenReady(false);
            stopped = true;
        }
        final Map<String, Object> map = new HashMap<>();
        map.put("playWhenReady", playWhenReady);
        map.put("state", state);
        map.put("isPlaying", isPlaying);
        map.put("suppressionReason", suppressionReason);
        map.put("suppressed", suppressed);
        map.put("focusDenied", focusDenied);
        map.put("stopped", stopped);
        result.success(map);
    }

    // Waits for the service to enter the foreground, it has to be there before the binding is released.
    private static void handleHoldForeground(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        if (!PlaybackService.holdForegroundWhilePaused()) {
            result.error("NOT_RUNNING", "playback service not running", null);
            return;
        }
        awaitForeground(result, SystemClock.uptimeMillis() + HOLD_FOREGROUND_WAIT_MS);
    }

    private static void handlePlayMuted(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        if (!PlaybackService.playMuted(() -> result.success(null))) {
            result.error("NOT_RUNNING", "playback service not running", null);
        }
    }

    private static void awaitForeground(MethodChannel.Result result, long deadline) {
        if (PlaybackService.isRunningInForeground()) {
            CLog.debug("RemoteControlBridge.awaitForeground", "Playback service is in the foreground", null);
            result.success(true);
            return;
        }
        if (SystemClock.uptimeMillis() >= deadline) {
            CLog.warn("RemoteControlBridge.awaitForeground", "Playback service did not enter the foreground, starting it from the background was probably not allowed", null);
            result.success(false);
            return;
        }
        mainHandler.postDelayed(() -> awaitForeground(result, deadline), HOLD_FOREGROUND_POLL_MS);
    }

    private static void handleDisconnectPlaybackService(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        if (controllerFuture != null) {
            CLog.debug("RemoteControlBridge.handleDisconnectPlaybackService", "Releasing playback service", null);
            MediaController.releaseFuture(controllerFuture);
            controllerFuture = null;
        }
        result.success(null);
    }

    private static void handleReleaseWakeLock(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        releaseWakeLock();
        result.success(null);
    }

    @Nullable
    private static MediaController connectedController() {
        if (controllerFuture == null || !controllerFuture.isDone()) return null;
        try {
            final MediaController controller = controllerFuture.get();
            return controller.isConnected() ? controller : null;
        } catch (Exception e) {
            return null;
        }
    }

    private static boolean connectedControllerIs(MediaController controller) {
        if (controllerFuture == null || !controllerFuture.isDone()) return false;
        try {
            return controllerFuture.get() == controller;
        } catch (Exception e) {
            return false;
        }
    }
}
