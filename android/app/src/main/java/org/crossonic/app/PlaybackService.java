/*
 * Copyright 2024-2026 Julian Hofmann (+ Crossonic contributors).
 *
 * This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/.
 */

package org.crossonic.app;

import android.app.PendingIntent;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import androidx.annotation.Nullable;
import androidx.annotation.OptIn;
import androidx.media3.common.MediaItem;
import androidx.media3.common.MediaMetadata;
import androidx.media3.common.Player;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.session.*;
import com.google.common.collect.ImmutableList;
import com.google.common.util.concurrent.Futures;
import com.google.common.util.concurrent.ListenableFuture;
import com.google.common.util.concurrent.MoreExecutors;
import org.jspecify.annotations.NonNull;

import java.util.HashMap;
import java.util.List;
import java.util.Map;

public class PlaybackService extends MediaLibraryService {
    private static PlaybackService instance;

    private MediaLibrarySession mediaSession;

    private static final SessionCommand CUSTOM_COMMAND_STOP = new SessionCommand("ACTION_STOP", Bundle.EMPTY);

    private static final long HOLD_FOREGROUND_TIMEOUT_MS = 10 * 60 * 1000;

    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private final Runnable releaseForegroundHold = () -> setHoldForeground(false);
    private boolean holdForeground = false;

    @OptIn(markerClass = UnstableApi.class)
    @Override
    public void onCreate() {
        super.onCreate();
        final CommandButton stopButton = new CommandButton.Builder(CommandButton.ICON_STOP).
                setDisplayName("Stop").setSessionCommand(CUSTOM_COMMAND_STOP).build();

        final CrossonicPlayer player = new CrossonicPlayer(this);
        player.setOnPlayRequested(() -> {
            if (holdForeground) {
                setHoldForeground(false);
            }
        });

        Intent intent = new Intent(this, MainActivity.class);
        PendingIntent pendingIntent = PendingIntent.getActivity(this, 0, intent, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);

        final MediaLibrarySession.Callback callback = new SessionCallback();
        mediaSession = new MediaLibrarySession.Builder(this, player, callback).
                setSessionActivity(pendingIntent).
                setMediaButtonPreferences(ImmutableList.of(stopButton)).build();
        instance = this;
        CLog.debug("PlaybackService.onCreate", "Created media session", null);
    }

    // The foreground only grants while-in-use if a play command entered or re-entered it.
    // Foreground entered for a remote command stays held until such a command arrives.
    public static boolean isForeground() {
        return instance != null && !instance.holdForeground && instance.isInForeground();
    }

    public static boolean isRunningInForeground() {
        return instance != null && instance.isInForeground();
    }

    // isPlaybackOngoing() stays true after Media3 leaves the foreground once the paused timeout expired.
    @OptIn(markerClass = UnstableApi.class)
    private boolean isInForeground() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            return getForegroundServiceType() != ServiceInfo.FOREGROUND_SERVICE_TYPE_NONE;
        }
        return isPlaybackOngoing();
    }

    // Plays the prepared queue muted for a moment, so the system picks this session for media buttons and Bluetooth.
    public static boolean playMuted(Runnable onDone) {
        if (instance == null) return false;
        instance.setHoldForeground(true);
        ((CrossonicPlayer) instance.mediaSession.getPlayer()).playMuted(onDone);
        return true;
    }

    // Media3 only starts the service when playback starts. A queue prepared by a remote command
    // without playback would otherwise be destroyed with the service once the remote control unbinds.
    // The hold ends when playback starts or after the timeout.
    public static boolean holdForegroundWhilePaused() {
        if (instance == null) return false;
        instance.setHoldForeground(true);
        return true;
    }

    @OptIn(markerClass = UnstableApi.class)
    private void setHoldForeground(boolean hold) {
        mainHandler.removeCallbacks(releaseForegroundHold);
        holdForeground = hold;
        if (hold) {
            mainHandler.postDelayed(releaseForegroundHold, HOLD_FOREGROUND_TIMEOUT_MS);
        }
        CLog.debug("PlaybackService.setHoldForeground", "Hold foreground while paused: " + hold, null);
        triggerNotificationUpdate();
    }

    @Override
    public void onUpdateNotification(@NonNull MediaSession session, boolean startInForegroundRequired) {
        super.onUpdateNotification(session, startInForegroundRequired || holdForeground);
    }

    @Override
    public MediaLibrarySession onGetSession(MediaSession.@NonNull ControllerInfo controllerInfo) {
        return mediaSession;
    }

    @Override
    public void onDestroy() {
        mainHandler.removeCallbacks(releaseForegroundHold);
        instance = null;
        mediaSession.getPlayer().release();
        mediaSession.release();
        mediaSession = null;
        CLog.debug("PlaybackService.onDestroy", "Media session released", null);
        super.onDestroy();
    }

    private class SessionCallback implements MediaLibrarySession.Callback {
        @OptIn(markerClass = UnstableApi.class)
        @Override
        public @NonNull ListenableFuture<LibraryResult<MediaItem>> onGetLibraryRoot(@NonNull MediaLibrarySession session, MediaSession.@NonNull ControllerInfo browser, @Nullable MediaLibraryService.LibraryParams params) {
            CLog.debug("SessionCallback.onGetLibraryRoot", "System requested library root", null);

            final var metadata = new MediaMetadata.Builder().setIsPlayable(false).setIsBrowsable(true).build();
            final var item = new MediaItem.Builder().setMediaId("crossonic_root").setMediaMetadata(metadata).build();

            final var extras = new Bundle();
            extras.putInt(MediaConstants.EXTRAS_KEY_CONTENT_STYLE_BROWSABLE, MediaConstants.EXTRAS_VALUE_CONTENT_STYLE_LIST_ITEM);
            extras.putInt(MediaConstants.EXTRAS_KEY_CONTENT_STYLE_PLAYABLE, MediaConstants.EXTRAS_VALUE_CONTENT_STYLE_LIST_ITEM);

            final var libraryParams = new LibraryParams.Builder().setOffline(params != null && params.isOffline).setExtras(extras).build();
            return Futures.immediateFuture(LibraryResult.ofItem(item, libraryParams));
        }

        @OptIn(markerClass = UnstableApi.class)
        @Override
        @SuppressWarnings("unchecked")
        public @NonNull ListenableFuture<LibraryResult<ImmutableList<MediaItem>>> onGetChildren(@NonNull MediaLibrarySession session, MediaSession.@NonNull ControllerInfo browser, @NonNull String parentId, int page, int pageSize, @Nullable MediaLibraryService.LibraryParams params) {
            CLog.debug("SessionCallback.onGetChildren", "System requested children for " + parentId, null);
            final Map<Object, Object> msgParams = new HashMap<>();
            msgParams.put("parentId", parentId);
            if (pageSize < Integer.MAX_VALUE) {
                msgParams.put("page", page);
                msgParams.put("pageSize", pageSize);
            }
            if (params != null) {
                msgParams.put("isOffline", params.isOffline);
                msgParams.put("isRecent", params.isRecent);
                msgParams.put("isSuggested", params.isSuggested);
            }
            final var future = FlutterIntegration.invokeMethod("onGetChildren", msgParams);
            return Futures.transformAsync(future, result -> Futures.immediateFuture(Mappings.buildLibraryResultMediaItemsFromMsg((Map<Object,Object>) result)), MoreExecutors.directExecutor());
        }

        @Override
        @SuppressWarnings("unchecked")
        public @NonNull ListenableFuture<LibraryResult<ImmutableList<MediaItem>>> onGetSearchResult(@NonNull MediaLibrarySession session, MediaSession.@NonNull ControllerInfo browser, @NonNull String query, int page, int pageSize, @Nullable MediaLibraryService.LibraryParams params) {
            CLog.debug("SessionCallback.onGetChildren", "System requested search result for query: " + query, null);
            final Map<Object, Object> msgParams = new HashMap<>();
            msgParams.put("query", query);
            if (pageSize < Integer.MAX_VALUE) {
                msgParams.put("page", page);
                msgParams.put("pageSize", pageSize);
            }
            if (params != null) {
                msgParams.put("isOffline", params.isOffline);
                msgParams.put("isRecent", params.isRecent);
                msgParams.put("isSuggested", params.isSuggested);
            }
            final var future = FlutterIntegration.invokeMethod("onGetSearchResult", msgParams);
            return Futures.transformAsync(future, result -> Futures.immediateFuture(Mappings.buildLibraryResultMediaItemsFromMsg((Map<Object,Object>)result)), MoreExecutors.directExecutor());
        }

        @Override
        public @NonNull ListenableFuture<LibraryResult<Void>> onSearch(@NonNull MediaLibrarySession session, MediaSession.@NonNull ControllerInfo browser, @NonNull String query, @Nullable MediaLibraryService.LibraryParams params) {
            CLog.debug("SessionCallback.onGetChildren", "System requested search for query: " + query, null);
            final Map<Object, Object> msgParams = new HashMap<>();
            msgParams.put("query", query);
            if (params != null) {
                msgParams.put("isOffline", params.isOffline);
                msgParams.put("isRecent", params.isRecent);
                msgParams.put("isSuggested", params.isSuggested);
            }
            final var future = FlutterIntegration.invokeMethod("onSearch", msgParams);
            return Futures.transformAsync(future, result -> {
                mediaSession.notifySearchResultChanged(browser, query, ((Number)result).intValue(), params);
                return Futures.immediateFuture(LibraryResult.ofVoid(params));
            }, MoreExecutors.directExecutor());
        }

        @Override
        public @NonNull ListenableFuture<List<MediaItem>> onAddMediaItems(@NonNull MediaSession mediaSession, MediaSession.@NonNull ControllerInfo controller, @NonNull List<MediaItem> mediaItems) {
            CLog.trace("SessionCallback.onAddMediaItems", "Immediately returning media items without modification", null);
            return Futures.immediateFuture(mediaItems);
        }

        @OptIn(markerClass = UnstableApi.class)
        @Override
        public MediaSession.@NonNull ConnectionResult onConnect(@NonNull MediaSession session, MediaSession.@NonNull ControllerInfo controller) {
            if (!controller.isTrusted()) {
                CLog.error("SessionCallback.onConnect", "Rejected connection attempt by " + controller.getPackageName() + " because it is not trusted", null);
                return MediaSession.ConnectionResult.reject();
            }
            if (session.isMediaNotificationController(controller)) {
                CLog.debug("SessionCallback.onConnect", "Connected to " + controller.getPackageName() + " with session commands", null);
                return new MediaSession.ConnectionResult.AcceptedResultBuilder(session)
                        .setAvailableSessionCommands(MediaSession.ConnectionResult.DEFAULT_SESSION_COMMANDS.buildUpon().add(CUSTOM_COMMAND_STOP).build())
                        .build();
            }
            CLog.debug("SessionCallback.onConnect", "Connected to " + controller.getPackageName() + " without session commands", null);
            return new MediaSession.ConnectionResult.AcceptedResultBuilder(session).build();
        }

        @Override
        public @NonNull ListenableFuture<SessionResult> onCustomCommand(@NonNull MediaSession session, MediaSession.@NonNull ControllerInfo controller, SessionCommand customCommand, @NonNull Bundle args) {
            if (customCommand.customAction.equals(CUSTOM_COMMAND_STOP.customAction)) {
                CLog.debug("SessionCallback.onCustomCommand", "Received stop command, stopping player", null);
                session.getPlayer().stop();
                return Futures.immediateFuture(new SessionResult(SessionResult.RESULT_SUCCESS));
            }
            CLog.warn("SessionCallback.onCustomCommand", "Received unknown custom command: " + customCommand.customAction, null);
            return MediaLibrarySession.Callback.super.onCustomCommand(session, controller, customCommand, args);
        }
    }
}
