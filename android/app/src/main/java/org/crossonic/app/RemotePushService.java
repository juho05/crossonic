/*
 * Copyright 2024-2026 Julian Hofmann (+ Crossonic contributors).
 *
 * This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/.
 */

package org.crossonic.app;

import androidx.annotation.NonNull;
import org.unifiedpush.android.connector.FailedReason;
import org.unifiedpush.android.connector.PushService;
import org.unifiedpush.android.connector.data.PublicKeySet;
import org.unifiedpush.android.connector.data.PushEndpoint;
import org.unifiedpush.android.connector.data.PushMessage;

import java.nio.charset.StandardCharsets;
import java.util.HashMap;
import java.util.Map;

public class RemotePushService extends PushService {
    @Override
    public void onNewEndpoint(@NonNull PushEndpoint endpoint, @NonNull String instance) {
        if (!RemoteControlBridge.INSTANCE.equals(instance)) return;
        final PublicKeySet keys = endpoint.getPubKeySet();
        CLog.info("RemotePushService.onNewEndpoint", "Received new endpoint (temporary: " + endpoint.getTemporary() + ", keys: " + (keys != null) + ")", null);
        final Map<String, Object> args = new HashMap<>();
        args.put("url", endpoint.getUrl());
        args.put("temporary", endpoint.getTemporary());
        if (keys != null) {
            args.put("pubKey", keys.getPubKey());
            args.put("auth", keys.getAuth());
        }
        RemoteControlBridge.dispatch("remote.onNewEndpoint", args);
    }

    @Override
    public void onMessage(@NonNull PushMessage message, @NonNull String instance) {
        if (!RemoteControlBridge.INSTANCE.equals(instance)) return;
        RemoteControlBridge.acquireWakeLock(this);
        if (!message.getDecrypted()) {
            CLog.warn("RemotePushService.onMessage", "Received message that could not be decrypted (" + message.getContent().length + " bytes), requesting sync", null);
            RemoteControlBridge.dispatch("remote.sync", null);
            return;
        }
        CLog.info("RemotePushService.onMessage", "Received push message (" + message.getContent().length + " bytes)", null);
        final Map<String, Object> args = new HashMap<>();
        args.put("payload", new String(message.getContent(), StandardCharsets.UTF_8));
        args.put("receivedAt", System.currentTimeMillis());
        RemoteControlBridge.dispatch("remote.onMessage", args);
    }

    @Override
    public void onRegistrationFailed(@NonNull FailedReason reason, @NonNull String instance) {
        if (!RemoteControlBridge.INSTANCE.equals(instance)) return;
        CLog.warn("RemotePushService.onRegistrationFailed", "Registration failed: " + reason.name(), null);
        final Map<String, Object> args = new HashMap<>();
        args.put("reason", reason.name());
        RemoteControlBridge.dispatch("remote.onRegistrationFailed", args);
    }

    @Override
    public void onUnregistered(@NonNull String instance) {
        if (!RemoteControlBridge.INSTANCE.equals(instance)) return;
        CLog.info("RemotePushService.onUnregistered", "Unregistered by distributor", null);
        RemoteControlBridge.dispatch("remote.onUnregistered", null);
    }

    @Override
    public void onTempUnavailable(@NonNull String instance) {
        if (!RemoteControlBridge.INSTANCE.equals(instance)) return;
        CLog.info("RemotePushService.onTempUnavailable", "Distributor temporarily unavailable", null);
        RemoteControlBridge.dispatch("remote.onTempUnavailable", null);
    }
}
