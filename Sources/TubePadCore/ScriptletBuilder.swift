import Foundation

/// Generates Brave/uBlock-compatible `.atDocumentStart` scriptlets, YouTube ad-JSON sanitizers,
/// Shorts SPA redirects, auto-dub original-audio enforcers, background playback hooks, and DOM bridges.
public enum ScriptletBuilder {
    /// Builds the complete `.atDocumentStart` page-world JavaScript payload.
    public static func buildDocumentStartScript(
        preferences: FilterPreferences,
        cosmeticCSS: String,
        iPadLayoutCSS: String,
        extraScriptlets: [AdblockScriptletRule] = []
    ) -> String {
        let configJSON = encodeConfigJSON(preferences: preferences)
        let cosmeticCSSLiteral = escapeJSString(cosmeticCSS)
        let layoutCSSLiteral = escapeJSString(iPadLayoutCSS)
        let extraCalls = buildExtraScriptletCalls(extraScriptlets)

        return """
        (() => {
            'use strict';
            if (window.__tubepadInitialized) {
                if (typeof window.__tubepadUpdateState === 'function') {
                    window.__tubepadUpdateState(\(configJSON), \(cosmeticCSSLiteral), \(layoutCSSLiteral));
                }
                return;
            }
            window.__tubepadInitialized = true;
            window.__tubepadConfig = \(configJSON);

            // 1. Style Injection & Live DOM Updater (no reload required on settings toggle)
            const ensureStyleElement = (id, cssText) => {
                const inject = () => {
                    let style = document.getElementById(id);
                    if (!style) {
                        style = document.createElement('style');
                        style.id = id;
                        (document.head || document.documentElement).appendChild(style);
                    }
                    if (style.textContent !== cssText) {
                        style.textContent = cssText;
                    }
                };
                if (document.head || document.documentElement) {
                    inject();
                } else {
                    document.addEventListener('DOMContentLoaded', inject, { once: true });
                }
            };

            window.__tubepadApplyCosmeticCSS = (cssText) => ensureStyleElement('tubepad-cosmetic-filters', cssText);
            window.__tubepadApplyLayoutCSS = (cssText) => {
                ensureStyleElement('tubepad-ipad-layout', cssText);
                if (document.documentElement && document.documentElement.classList) {
                    document.documentElement.classList.toggle('tubepad-browse-mode', window.__tubepadRole === 'browse');
                }
            };
            window.__tubepadUpdateState = (newConfig, newCosmeticCSS, newLayoutCSS) => {
                if (newConfig && typeof newConfig === 'object') {
                    window.__tubepadConfig = newConfig;
                }
                if (typeof newCosmeticCSS === 'string') {
                    window.__tubepadApplyCosmeticCSS(newCosmeticCSS);
                }
                if (typeof newLayoutCSS === 'string') {
                    window.__tubepadApplyLayoutCSS(newLayoutCSS);
                }
                if (window.__tubepadConfig.blockShorts && typeof redirectIfShortsURL === 'function') {
                    redirectIfShortsURL(window.location.href);
                }
                if (window.__tubepadConfig.blockAutoDubbedAudio && typeof enforceOriginalAudioTrack === 'function') {
                    enforceOriginalAudioTrack();
                }
            };

            window.__tubepadApplyCosmeticCSS(\(cosmeticCSSLiteral));
            window.__tubepadApplyLayoutCSS(\(layoutCSSLiteral));

            // 2. Brave / uBlock Scriptlet Primitives
            const scriptlets = {
                'set-constant': (path, rawValue) => {
                    let val = rawValue;
                    if (rawValue === 'undefined') val = undefined;
                    else if (rawValue === 'null') val = null;
                    else if (rawValue === 'true') val = true;
                    else if (rawValue === 'false') val = false;
                    else if (rawValue === 'noopFunc') val = () => {};
                    else if (rawValue === 'trueFunc') val = () => true;
                    else if (rawValue === 'falseFunc') val = () => false;
                    else if (rawValue === 'emptyObj') val = {};
                    else if (rawValue === 'emptyArr') val = [];
                    else if (!Number.isNaN(Number(rawValue)) && rawValue !== '') val = Number(rawValue);

                    const parts = String(path || '').split('.').filter(Boolean);
                    if (!parts.length) return;
                    let target = window;
                    for (let i = 0; i < parts.length - 1; i++) {
                        const key = parts[i];
                        if (target[key] == null || typeof target[key] !== 'object') {
                            target[key] = {};
                        }
                        target = target[key];
                    }
                    const leaf = parts[parts.length - 1];
                    try {
                        Object.defineProperty(target, leaf, {
                            configurable: true,
                            get: () => val,
                            set: () => {}
                        });
                    } catch (_) {}
                },

                'abort-on-property-read': (path) => {
                    const parts = String(path || '').split('.').filter(Boolean);
                    if (!parts.length) return;
                    let target = window;
                    for (let i = 0; i < parts.length - 1; i++) {
                        const key = parts[i];
                        if (target[key] == null || typeof target[key] !== 'object') {
                            target[key] = {};
                        }
                        target = target[key];
                    }
                    const leaf = parts[parts.length - 1];
                    const marker = 'tubepad-aopr-' + path;
                    try {
                        Object.defineProperty(target, leaf, {
                            configurable: true,
                            get: () => { throw new ReferenceError(marker); },
                            set: () => {}
                        });
                    } catch (_) {}
                },

                'abort-on-property-write': (path) => {
                    const parts = String(path || '').split('.').filter(Boolean);
                    if (!parts.length) return;
                    let target = window;
                    for (let i = 0; i < parts.length - 1; i++) {
                        const key = parts[i];
                        if (target[key] == null || typeof target[key] !== 'object') {
                            target[key] = {};
                        }
                        target = target[key];
                    }
                    const leaf = parts[parts.length - 1];
                    const marker = 'tubepad-aopw-' + path;
                    try {
                        Object.defineProperty(target, leaf, {
                            configurable: true,
                            get: () => undefined,
                            set: () => { throw new ReferenceError(marker); }
                        });
                    } catch (_) {}
                },

                'json-prune': (pathsArg) => {
                    const keys = String(pathsArg || '').split(/\\s+/).filter(Boolean);
                    if (keys.length) {
                        keys.forEach((k) => pruneKeys.add(k));
                    }
                },

                'brave-yt-sabr-fix': () => {
                    // Ensures SABR/player ad config objects never stall playback when ad endpoints are blocked
                    pruneKeys.add('adPlacements');
                    pruneKeys.add('playerAds');
                    pruneKeys.add('adSlots');
                    pruneKeys.add('adBreakHeartbeatParams');
                }
            };
            scriptlets['set'] = scriptlets['set-constant'];
            scriptlets['trusted-set-constant'] = scriptlets['set-constant'];
            scriptlets['aopr'] = scriptlets['abort-on-property-read'];
            scriptlets['aopw'] = scriptlets['abort-on-property-write'];

            // 3. YouTube JSON / Player Ad Pruner
            const pruneKeys = new Set([
                'adPlacements',
                'playerAds',
                'adSlots',
                'adBreakHeartbeatParams',
                'auxiliaryUi.messageRenderers.upsellDialogRenderer'
            ]);

            const deletePath = (obj, path) => {
                if (!obj || typeof obj !== 'object') return;
                const parts = path.split('.');
                let cur = obj;
                for (let i = 0; i < parts.length - 1; i++) {
                    if (cur == null || typeof cur !== 'object') return;
                    cur = cur[parts[i]];
                }
                if (cur && typeof cur === 'object' && parts[parts.length - 1] in cur) {
                    delete cur[parts[parts.length - 1]];
                }
            };

            const sanitizeYouTubePayload = (root) => {
                if (!root || typeof root !== 'object' || !window.__tubepadConfig.coreAdsEnabled) {
                    return root;
                }
                for (const keyPath of pruneKeys) {
                    deletePath(root, keyPath);
                }
                if (root.playerResponse && typeof root.playerResponse === 'object') {
                    for (const keyPath of pruneKeys) {
                        deletePath(root.playerResponse, keyPath);
                    }
                }
                return root;
            };

            // Intercept ytInitialPlayerResponse & ytInitialData before player boot
            const wrapGlobalPayload = (propName) => {
                let internalVal = window[propName];
                if (internalVal) sanitizeYouTubePayload(internalVal);
                try {
                    Object.defineProperty(window, propName, {
                        configurable: true,
                        get: () => internalVal,
                        set: (nextVal) => {
                            internalVal = sanitizeYouTubePayload(nextVal);
                        }
                    });
                } catch (_) {}
            };
            wrapGlobalPayload('ytInitialPlayerResponse');
            wrapGlobalPayload('ytInitialData');

            // Wrap JSON.parse & Response.prototype.json for dynamic SPA player requests
            const origJSONParse = JSON.parse;
            JSON.parse = function(text, reviver) {
                const parsed = origJSONParse.call(this, text, reviver);
                if (parsed && typeof parsed === 'object' &&
                    ('adPlacements' in parsed || 'playerAds' in parsed || 'adSlots' in parsed || 'playerResponse' in parsed)) {
                    return sanitizeYouTubePayload(parsed);
                }
                return parsed;
            };

            const origResponseJSON = Response.prototype.json;
            Response.prototype.json = function() {
                return origResponseJSON.call(this).then((data) => sanitizeYouTubePayload(data));
            };

            // Execute Brave extra scriptlets parsed from lists
            \(extraCalls)

            // 4. Residual Ad-Overlay Auto-Skip Safeguard
            const skipResidualAdIfNeeded = () => {
                if (!window.__tubepadConfig.coreAdsEnabled) return;
                const player = document.getElementById('movie_player');
                const video = document.querySelector('video.html5-main-video');
                if (player && player.classList.contains('ad-showing') && video) {
                    if (Number.isFinite(video.duration) && video.duration > 0) {
                        video.currentTime = video.duration;
                    }
                    video.muted = true;
                }
                const skipBtn = document.querySelector('.ytp-ad-skip-button, .ytp-skip-ad-button, .ytp-ad-skip-button-modern');
                if (skipBtn && typeof skipBtn.click === 'function') {
                    skipBtn.click();
                }
            };

            // 5. Shorts URL Redirect Guard
            const redirectIfShortsURL = (rawURL) => {
                if (!window.__tubepadConfig.blockShorts || !rawURL) return false;
                try {
                    const parsed = new URL(rawURL, window.location.origin);
                    const match = parsed.pathname.match(/^\\/shorts\\/([A-Za-z0-9_-]{6,20})/);
                    if (match) {
                        const target = 'https://www.youtube.com/watch?v=' + match[1];
                        if (window.location.href !== target) {
                            window.location.replace(target);
                        }
                        return true;
                    }
                } catch (_) {}
                return false;
            };

            redirectIfShortsURL(window.location.href);
            const maybeForwardBrowseWatch = (rawURL) => {
                if (window.__tubepadRole !== 'browse' || !rawURL) return false;
                try {
                    const parsed = new URL(rawURL, window.location.origin);
                    const isShorts = /^\\/shorts\\/([A-Za-z0-9_-]{6,20})/.exec(parsed.pathname);
                    let targetURL = parsed;
                    if (isShorts && window.__tubepadConfig.blockShorts) {
                        targetURL = new URL('https://www.youtube.com/watch?v=' + isShorts[1]);
                    }
                    if (targetURL.pathname === '/watch' && targetURL.searchParams.get('v')) {
                        const bridge = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.tubePadBridge;
                        if (bridge) {
                            bridge.postMessage({ type: 'openVideo', url: targetURL.toString() });
                            return true;
                        }
                    }
                } catch (_) {}
                return false;
            };

            document.addEventListener('click', (e) => {
                if (window.__tubepadRole !== 'browse') return;
                const anchor = e.target && e.target.closest ? e.target.closest('a[href]') : null;
                if (!anchor) return;
                const href = anchor.getAttribute('href');
                if (href && maybeForwardBrowseWatch(href)) {
                    e.preventDefault();
                    e.stopPropagation();
                }
            }, true);

            const origPushState = history.pushState;
            history.pushState = function(state, title, url) {
                if (url && maybeForwardBrowseWatch(url)) return;
                if (url && redirectIfShortsURL(url)) return;
                const res = origPushState.apply(this, arguments);
                setTimeout(reportStateToNative, 150);
                return res;
            };
            const origReplaceState = history.replaceState;
            history.replaceState = function(state, title, url) {
                if (url && redirectIfShortsURL(url)) return;
                return origReplaceState.apply(this, arguments);
            };
            window.addEventListener('yt-navigate-start', (e) => {
                const detailURL = e && e.detail && e.detail.url;
                if (detailURL && redirectIfShortsURL(detailURL)) {
                    e.preventDefault();
                }
            }, true);

            // 6. Auto-Dubbed Audio Track Enforcer (prefer original audio)
            const enforceOriginalAudioTrack = () => {
                if (!window.__tubepadConfig.blockAutoDubbedAudio) return;
                const player = document.getElementById('movie_player');
                if (!player || typeof player.getAvailableAudioTracks !== 'function' || typeof player.setAudioTrack !== 'function') {
                    return;
                }
                try {
                    const tracks = player.getAvailableAudioTracks();
                    if (!Array.isArray(tracks) || tracks.length <= 1) return;
                    const current = typeof player.getAudioTrack === 'function' ? player.getAudioTrack() : null;
                    const currentName = String((current && (current.name || current.displayName || current.id)) || '').toLowerCase();
                    const isCurrentlyOriginal = current && (current.isOriginal === true || currentName.includes('original'));
                    if (isCurrentlyOriginal) return;

                    const originalTrack = tracks.find((t) => {
                        const label = String((t && (t.name || t.displayName || t.id)) || '').toLowerCase();
                        return t.isOriginal === true || label.includes('original') || (!label.includes('auto-dubbed') && !label.includes('auto dubbed') && String(t.id || '').includes('.4'));
                    });
                    if (originalTrack && originalTrack !== current) {
                        player.setAudioTrack(originalTrack);
                    }
                } catch (_) {}
            };

            // 7. Background Audio & Minimize/Maximize Playback Preservation
            window.__tubepadKeepPlayingUntil = 0;
            window.__tubepadUserPaused = false;

            const attachPauseGuard = (video) => {
                if (!video || video.__tpPauseGuarded) return;
                video.__tpPauseGuarded = true;
                video.addEventListener('play', () => {
                    window.__tubepadUserPaused = false;
                }, true);
                video.addEventListener('pause', () => {
                    if (Date.now() < window.__tubepadKeepPlayingUntil && !video.ended && !window.__tubepadUserPaused) {
                        video.play().catch(() => {});
                        setTimeout(() => {
                            if (Date.now() < window.__tubepadKeepPlayingUntil && video.paused && !video.ended && !window.__tubepadUserPaused) {
                                video.play().catch(() => {});
                            }
                        }, 80);
                    }
                }, true);
            };

            // Track intentional user pauses (explicit pause button immediately; video surface only if click actually pauses it)
            document.addEventListener('click', (e) => {
                if (window.__tubepadRole !== 'player') return;
                const t = e.target;
                if (!t || !t.closest) return;
                if (t.closest('.ytp-play-button, button[aria-label*="Pause"], button[aria-label*="Play"]')) {
                    const v = document.querySelector('video.html5-main-video');
                    if (v && !v.paused) {
                        window.__tubepadUserPaused = true;
                        window.__tubepadKeepPlayingUntil = 0;
                    } else {
                        window.__tubepadUserPaused = false;
                    }
                } else if (t.closest('video.html5-main-video')) {
                    setTimeout(() => {
                        const v = document.querySelector('video.html5-main-video');
                        if (v && v.paused && document.visibilityState === 'visible') {
                            window.__tubepadUserPaused = true;
                            window.__tubepadKeepPlayingUntil = 0;
                        } else if (v && !v.paused) {
                            window.__tubepadUserPaused = false;
                        }
                    }, 60);
                }
            }, true);

            window.__tubepadPreservePlayback = (ms) => {
                window.__tubepadUserPaused = false;
                window.__tubepadKeepPlayingUntil = Math.max(window.__tubepadKeepPlayingUntil, Date.now() + (ms || 3500));
                const video = document.querySelector('video.html5-main-video');
                attachPauseGuard(video);
                if (video && video.paused && !video.ended) {
                    video.play().catch(() => {});
                }
                if (!window.__tpKeepTimer) {
                    window.__tpKeepTimer = setInterval(() => {
                        if (Date.now() < window.__tubepadKeepPlayingUntil && !window.__tubepadUserPaused) {
                            const v = document.querySelector('video.html5-main-video');
                            attachPauseGuard(v);
                            if (v && v.paused && !v.ended) {
                                v.play().catch(() => {});
                            }
                        } else {
                            clearInterval(window.__tpKeepTimer);
                            window.__tpKeepTimer = null;
                        }
                    }, 80);
                }
            };

            window.addEventListener('visibilitychange', (evt) => {
                if (window.__tubepadRole !== 'player') return;
                const video = document.querySelector('video.html5-main-video');
                if ((video && !video.paused && !video.ended) || (Date.now() < window.__tubepadKeepPlayingUntil && !window.__tubepadUserPaused)) {
                    evt.stopImmediatePropagation();
                    window.__tubepadPreservePlayback(2500);
                }
            }, true);

            // 8. Native Bridge (Playback State + Sidebar Subscriptions & Playlists Sync)
            const reportStateToNative = () => {
                const bridge = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.tubePadBridge;
                if (!bridge) return;

                const video = document.querySelector('video.html5-main-video');
                attachPauseGuard(video);
                const player = document.getElementById('movie_player');
                const videoData = (player && typeof player.getVideoData === 'function') ? player.getVideoData() : null;
                const titleEl = document.querySelector('h1.ytd-watch-metadata yt-formatted-string, .slim-video-information-title .yt-core-attributed-string');
                const channelEl = document.querySelector('ytd-watch-metadata ytd-channel-name a, .slim-owner-channel-name');
                const resolvedTitle = (videoData && videoData.title) ? String(videoData.title).trim() : (titleEl ? titleEl.textContent.trim() : '');
                const resolvedChannel = (videoData && videoData.author) ? String(videoData.author).trim() : (channelEl ? channelEl.textContent.trim() : '');
                const resolvedVideoID = (videoData && videoData.video_id) ? String(videoData.video_id).trim() : '';

                const channels = [];
                const seenChan = new Set();
                document.querySelectorAll('ytd-guide-subscriptions-section-renderer ytd-guide-entry-renderer a#endpoint').forEach((a) => {
                    const href = a.getAttribute('href') || '';
                    const title = (a.getAttribute('title') || a.textContent || '').trim();
                    if (href && title && !href.includes('/feed/channels') && !seenChan.has(href)) {
                        seenChan.add(href);
                        channels.push({ title, path: href });
                    }
                });

                const playlists = [];
                const seenPL = new Set();
                document.querySelectorAll('ytd-guide-section-renderer a#endpoint[href*="/playlist?list="]').forEach((a) => {
                    const href = a.getAttribute('href') || '';
                    const title = (a.getAttribute('title') || a.textContent || '').trim();
                    if (href && title && !seenPL.has(href)) {
                        seenPL.add(href);
                        playlists.push({ title, path: href });
                    }
                });

                const topics = [];
                const seenTopics = new Set();
                document.querySelectorAll('ytm-chip-cloud-chip-renderer, ytd-chip-cloud-chip-renderer, yt-chip-cloud-chip-renderer').forEach((chip) => {
                    const label = (chip.innerText || chip.getAttribute('aria-label') || '').trim();
                    if (!label || label.length > 36) return;
                    if (window.__tubepadConfig && window.__tubepadConfig.blockShorts && label.toLowerCase() === 'shorts') return;
                    if (!seenTopics.has(label.toLowerCase())) {
                        seenTopics.add(label.toLowerCase());
                        topics.push(label);
                    }
                });

                if (video && !video.__tpMetaBound) {
                    video.__tpMetaBound = true;
                    video.addEventListener('loadedmetadata', reportStateToNative);
                    video.addEventListener('resize', reportStateToNative);
                    video.addEventListener('webkitpresentationmodechanged', reportStateToNative);
                    video.addEventListener('enterpictureinpicture', reportStateToNative);
                    video.addEventListener('leavepictureinpicture', reportStateToNative);
                }

                const preservingPlayback = Date.now() < window.__tubepadKeepPlayingUntil && !window.__tubepadUserPaused;
                bridge.postMessage({
                    type: 'stateUpdate',
                    url: window.location.href,
                    videoID: resolvedVideoID,
                    isPlaying: Boolean((video && !video.paused && !video.ended) || (preservingPlayback && video && !video.ended)),
                    videoTitle: resolvedTitle,
                    channelName: resolvedChannel,
                    currentTime: video ? (video.currentTime || 0) : 0,
                    duration: video ? (video.duration || 0) : 0,
                    videoWidth: video ? (video.videoWidth || 0) : 0,
                    videoHeight: video ? (video.videoHeight || 0) : 0,
                    isPiP: Boolean(document.pictureInPictureElement || (video && video.webkitPresentationMode === 'picture-in-picture')),
                    channels: channels.slice(0, 25),
                    playlists: playlists.slice(0, 20),
                    topics: topics.slice(0, 24)
                });
            };

            window.__tubepadSelectTopicTag = (label) => {
                const targetLower = String(label || '').trim().toLowerCase();
                if (!targetLower) return false;
                const chips = Array.from(document.querySelectorAll('ytm-chip-cloud-chip-renderer, ytd-chip-cloud-chip-renderer, yt-chip-cloud-chip-renderer'));
                const match = chips.find((chip) => (chip.innerText || chip.getAttribute('aria-label') || '').trim().toLowerCase() === targetLower);
                if (match) {
                    const clickable = match.querySelector('a, button, [role="tab"], .chip-container') || match;
                    clickable.click();
                    return true;
                }
                return false;
            };

            window.__tubepadSetPiPMode = (enabled) => {
                if (document.documentElement && document.documentElement.classList) {
                    document.documentElement.classList.toggle('tubepad-pip-mode', Boolean(enabled));
                    if (enabled) {
                        document.documentElement.classList.remove('tubepad-miniplayer-mode');
                    }
                    window.dispatchEvent(new Event('resize'));
                }
            };

            window.__tubepadSetMiniPlayerMode = (enabled) => {
                if (document.documentElement && document.documentElement.classList) {
                    document.documentElement.classList.toggle('tubepad-miniplayer-mode', Boolean(enabled));
                    window.dispatchEvent(new Event('resize'));
                    setTimeout(() => window.dispatchEvent(new Event('resize')), 80);
                    setTimeout(() => window.dispatchEvent(new Event('resize')), 260);
                }
            };

            window.__tubepadSeekBy = (deltaSeconds) => {
                const video = document.querySelector('video.html5-main-video');
                if (!video) return;
                const target = Math.max(0, Math.min(Number.isFinite(video.duration) ? video.duration : Infinity, (video.currentTime || 0) + Number(deltaSeconds || 0)));
                video.currentTime = target;
            };

            window.__tubepadPlayVideoID = (videoID) => {
                if (!videoID) return false;
                window.__tubepadPreservePlayback(4500);
                const player = document.getElementById('movie_player');
                const video = document.querySelector('video.html5-main-video');
                if (player && typeof player.loadVideoById === 'function') {
                    try {
                        player.loadVideoById(String(videoID));
                        if (typeof player.unMute === 'function') player.unMute();
                        if (typeof player.playVideo === 'function') player.playVideo();
                        if (video) {
                            video.muted = false;
                            video.play().catch(() => {});
                        }
                        setTimeout(reportStateToNative, 200);
                        return true;
                    } catch (_) {}
                }
                return false;
            };

            window.__tubepadPlayNextVideo = () => {
                window.__tubepadPreservePlayback(4500);
                const player = document.getElementById('movie_player');
                const video = document.querySelector('video.html5-main-video');
                const videoData = (player && typeof player.getVideoData === 'function') ? player.getVideoData() : null;
                let currentVid = (videoData && videoData.video_id) ? String(videoData.video_id) : '';
                if (!currentVid) {
                    try { currentVid = new URL(window.location.href).searchParams.get('v') || ''; } catch (_) {}
                }

                // Prefer instant loadVideoById from next button or Up Next candidate
                let nextID = '';
                const nextBtn = document.querySelector('a.ytp-next-button[href*="/watch"]');
                if (nextBtn && nextBtn.href) {
                    try { nextID = new URL(nextBtn.href, window.location.origin).searchParams.get('v') || ''; } catch (_) {}
                }
                if (!nextID) {
                    const links = Array.from(document.querySelectorAll('.related-items-container a[href*="/watch?v="], a[href*="/watch?v="]'));
                    for (const a of links) {
                        try {
                            const v = new URL(a.href, window.location.origin).searchParams.get('v');
                            if (v && v !== currentVid && getComputedStyle(a).display !== 'none') {
                                nextID = v;
                                break;
                            }
                        } catch (_) {}
                    }
                }

                if (nextID && window.__tubepadPlayVideoID(nextID)) {
                    return nextID;
                }
                if (player && typeof player.nextVideo === 'function') {
                    try {
                        player.nextVideo();
                        if (typeof player.unMute === 'function') player.unMute();
                        if (video) { video.muted = false; video.play().catch(() => {}); }
                        setTimeout(reportStateToNative, 250);
                        return 'nextVideo';
                    } catch (_) {}
                }
                return '';
            };

            // Route MacBook hardware MediaSession prev/next keys directly through TubePad so playback stays unpaused
            if (typeof navigator !== 'undefined' && navigator.mediaSession && typeof navigator.mediaSession.setActionHandler === 'function') {
                const origSetHandler = navigator.mediaSession.setActionHandler.bind(navigator.mediaSession);
                const forwardTrackAction = (type) => {
                    window.__tubepadPreservePlayback(4500);
                    const bridge = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.tubePadBridge;
                    if (bridge) bridge.postMessage({ type });
                };
                try {
                    origSetHandler('previoustrack', () => forwardTrackAction('previousVideo'));
                    origSetHandler('nexttrack', () => forwardTrackAction('nextVideo'));
                } catch (_) {}
                navigator.mediaSession.setActionHandler = function(action, handler) {
                    if (action === 'previoustrack') {
                        return origSetHandler('previoustrack', () => forwardTrackAction('previousVideo'));
                    }
                    if (action === 'nexttrack') {
                        return origSetHandler('nexttrack', () => forwardTrackAction('nextVideo'));
                    }
                    return origSetHandler(action, handler);
                };
            }

            window.__tubepadIsTypingInPage = () => {
                const el = document.activeElement;
                if (!el) return false;
                const tag = (el.tagName || '').toLowerCase();
                return tag === 'input' || tag === 'textarea' || tag === 'select' || el.isContentEditable;
            };

            document.addEventListener('keydown', (e) => {
                if (e.metaKey || e.ctrlKey || e.altKey || e.shiftKey) return;
                if (window.__tubepadIsTypingInPage()) return;
                const key = (e.key || '').toLowerCase();
                if (key === 'p' && document.querySelector('video.html5-main-video')) {
                    e.preventDefault();
                    e.stopImmediatePropagation();
                    window.__tubepadPlayerControl('togglePiP');
                }
            }, true);

            window.__tubepadPlayerControl = (action) => {
                const video = document.querySelector('video.html5-main-video');
                attachPauseGuard(video);
                const player = document.getElementById('movie_player');
                if (action === 'togglePlay' && video) {
                    if (video.paused) {
                        window.__tubepadUserPaused = false;
                        video.play().catch(() => {});
                    } else {
                        window.__tubepadUserPaused = true;
                        window.__tubepadKeepPlayingUntil = 0;
                        video.pause();
                    }
                } else if (action === 'pause') {
                    window.__tubepadUserPaused = true;
                    window.__tubepadKeepPlayingUntil = 0;
                    if (video) video.pause();
                } else if (action === 'play' && video) {
                    window.__tubepadUserPaused = false;
                    video.play().catch(() => {});
                } else if (action === 'togglePiP') {
                    const bridge = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.tubePadBridge;
                    if (bridge) {
                        bridge.postMessage({ type: 'toggleNativePiP' });
                    } else {
                        window.__tubepadToggleSystemPiP();
                    }
                } else if (action === 'toggleFullscreen') {
                    const fsBtn = document.querySelector('.ytp-fullscreen-button');
                    if (fsBtn) fsBtn.click();
                    else if (player && player.requestFullscreen) player.requestFullscreen().catch(() => {});
                }
                setTimeout(reportStateToNative, 100);
            };

            window.__tubepadToggleSystemPiP = () => {
                const video = document.querySelector('video.html5-main-video');
                if (!video) return false;
                attachPauseGuard(video);
                window.__tubepadPreservePlayback(4500);
                try {
                    if (typeof video.webkitSupportsPresentationMode === 'function' && video.webkitSupportsPresentationMode('picture-in-picture')) {
                        const next = video.webkitPresentationMode === 'picture-in-picture' ? 'inline' : 'picture-in-picture';
                        video.webkitSetPresentationMode(next);
                        setTimeout(reportStateToNative, 120);
                        return true;
                    }
                    if (document.pictureInPictureElement) {
                        document.exitPictureInPicture().catch(() => {});
                        setTimeout(reportStateToNative, 120);
                        return true;
                    }
                    if (typeof video.requestPictureInPicture === 'function') {
                        video.requestPictureInPicture().catch(() => {});
                        setTimeout(reportStateToNative, 120);
                        return true;
                    }
                } catch (_) {}
                return false;
            };

            const collapseEmptyGridTiles = () => {
                if (window.__tubepadRole !== 'browse') return;
                document.querySelectorAll('ytd-rich-item-renderer, ytm-rich-item-renderer, ytm-rich-section-renderer, ytm-video-with-context-renderer, ytm-compact-playlist-renderer, ytm-compact-radio-renderer, ytm-compact-channel-renderer, ytm-universal-watch-card-renderer, ytm-shelf-renderer').forEach((tile) => {
                    const hasVisibleWatchLink = Array.from(tile.querySelectorAll('a[href*="/watch"], a[href*="/playlist"], a[href*="/channel"], a[href*="/@"]')).some((a) => {
                        return getComputedStyle(a).display !== 'none';
                    });
                    if (hasVisibleWatchLink) {
                        if (tile.hasAttribute('data-tubepad-empty')) tile.removeAttribute('data-tubepad-empty');
                        return;
                    }
                    const hasHiddenBlockedChild = Array.from(tile.querySelectorAll('ytm-shorts-lockup-view-model, ytm-reel-shelf-renderer, ytd-reel-shelf-renderer, ytd-ad-slot-renderer, ytm-ad-slot-renderer, ad-slot-renderer, ytm-promoted-sparkles-web-renderer, ytm-search-bar-entry-point-view-model, ytm-brand-video-singleton-renderer, a[href*="/shorts/"], a[href*="/playables"], .badge-style-type-members-only')).some((ch) => {
                        return getComputedStyle(ch).display === 'none';
                    });
                    const isCompletelyBlank = (tile.innerText || '').trim() === '' && !tile.querySelector('img, video');
                    if (hasHiddenBlockedChild || isCompletelyBlank) {
                        tile.setAttribute('data-tubepad-empty', '1');
                    }
                });
            };

            const autoUnmuteOncePerVideo = () => {
                if (window.__tubepadRole !== 'player') return;
                const video = document.querySelector('video.html5-main-video');
                attachPauseGuard(video);
                const player = document.getElementById('movie_player');
                if (!video) return;
                const videoData = (player && typeof player.getVideoData === 'function') ? player.getVideoData() : null;
                let currentVid = (videoData && videoData.video_id) ? String(videoData.video_id) : '';
                if (!currentVid) {
                    try {
                        currentVid = new URL(window.location.href).searchParams.get('v') || window.location.pathname;
                    } catch (_) {
                        currentVid = window.location.href;
                    }
                }
                if (!currentVid || window.__tubepadUnmutedVid === currentVid) return;

                const unmuteBtn = document.querySelector('button.ytp-unmute, .ytp-unmute');
                if (unmuteBtn || video.muted || (player && typeof player.isMuted === 'function' && player.isMuted())) {
                    window.__tubepadUnmutedVid = currentVid;
                    try {
                        if (player && typeof player.unMute === 'function') player.unMute();
                        video.muted = false;
                        if (video.volume === 0) video.volume = 1;
                    } catch (_) {}
                }
            };

            const combinePlaylistAndSuggestedPanel = () => {
                if (window.__tubepadRole !== 'player') return;
                const rel = document.querySelector('.related-items-container');
                const ep = document.querySelector('ytm-engagement-panel-section-list-renderer.engagement-panel-playlist');
                if (!rel || !ep) return;
                const wrap = ep.closest('ytm-engagement-panel');
                if (wrap) {
                    wrap.setAttribute('data-tubepad-docked-wrap', '1');
                }
                if (ep.parentElement !== rel) {
                    rel.prepend(ep);
                }
                // Hide duplicate suggested video cards already present in the Mix/Playlist queue above
                const playlistIDs = new Set();
                ep.querySelectorAll('a[href*="/watch"]').forEach((a) => {
                    try {
                        const v = new URL(a.href, window.location.origin).searchParams.get('v');
                        if (v) playlistIDs.add(v);
                    } catch (_) {}
                });
                if (playlistIDs.size > 0) {
                    rel.querySelectorAll('ytm-video-with-context-renderer, ytm-compact-video-renderer').forEach((card) => {
                        if (ep.contains(card)) return;
                        const link = card.querySelector('a[href*="/watch"]');
                        if (!link) return;
                        try {
                            const v = new URL(link.href, window.location.origin).searchParams.get('v');
                            if (v && playlistIDs.has(v)) {
                                card.setAttribute('data-tubepad-empty', '1');
                            }
                        } catch (_) {}
                    });
                }
            };

            setInterval(() => {
                skipResidualAdIfNeeded();
                enforceOriginalAudioTrack();
                autoUnmuteOncePerVideo();
                collapseEmptyGridTiles();
                combinePlaylistAndSuggestedPanel();
                reportStateToNative();
            }, 900);

            document.addEventListener('yt-navigate-finish', () => {
                setTimeout(() => {
                    enforceOriginalAudioTrack();
                    reportStateToNative();
                }, 250);
            });
        })();
        """
    }

    /// Generates JavaScript snippet to update cosmetic CSS & config live in an already-loaded `WKWebView`.
    public static func buildLiveUpdateCall(
        preferences: FilterPreferences,
        cosmeticCSS: String,
        iPadLayoutCSS: String
    ) -> String {
        let configJSON = encodeConfigJSON(preferences: preferences)
        let cosmeticLiteral = escapeJSString(cosmeticCSS)
        let layoutLiteral = escapeJSString(iPadLayoutCSS)
        return """
        if (typeof window.__tubepadUpdateState === 'function') {
            window.__tubepadUpdateState(\(configJSON), \(cosmeticLiteral), \(layoutLiteral));
        }
        """
    }

    private static func buildExtraScriptletCalls(_ rules: [AdblockScriptletRule]) -> String {
        let applicable = rules.filter { $0.applies(toHost: "www.youtube.com") }
        guard !applicable.isEmpty else { return "" }
        return applicable.map { rule in
            let nameLit = escapeJSString(rule.name)
            let argsLit = rule.arguments.map { escapeJSString($0) }.joined(separator: ", ")
            return "if (scriptlets[\(nameLit)]) { try { scriptlets[\(nameLit)](\(argsLit)); } catch (_) {} }"
        }.joined(separator: "\n            ")
    }

    private static func encodeConfigJSON(preferences: FilterPreferences) -> String {
        guard let data = try? JSONEncoder().encode(preferences),
              let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }

    static func escapeJSString(_ string: String) -> String {
        guard let data = try? JSONEncoder().encode(string),
              let encoded = String(data: data, encoding: .utf8) else {
            return "\"\""
        }
        return encoded
    }
}
