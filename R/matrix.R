#' @title Matrix adapter
#' @description chat.api methods for Matrix, delegating to the suggested
#'   mx.client package.

#' Create a Matrix chat client
#'
#' Wraps an \code{mx.client} client config (see
#' \code{mx.client::mx_client_load()}). The sync cursor lives inside the
#' mx.client config; with \code{save_cursor = TRUE} every poll persists
#' it, so a restarted process resumes where it left off.
#'
#' @param app Application namespace passed to
#'   \code{mx.client::mx_client_load()}, defaulting to "chat.api" for the
#'   load. NULL (the default) is also what gets forwarded to
#'   \code{mx_sync_update()}, which leaves the wrapped config's own
#'   \code{app}/\code{path} attributes in charge of where the cursor is
#'   persisted. Naming an app here overrides them, so only name one when
#'   this adapter owns the config file.
#' @param path Explicit config path, or NULL for the app default.
#' @param save_cursor Logical. Persist the sync token after each poll,
#'   through mx.client, into the config file the wrapped client points
#'   at. Pass FALSE only if you persist \code{chat_poll()}'s
#'   \code{cursor} yourself; nothing else writes it, so a FALSE that
#'   isn't paired with a save makes every restart replay history from a
#'   frozen token.
#' @param mx A ready mx.client client config to wrap, for consumers
#'   that already load and manage one; NULL (default) loads via
#'   \code{app}/\code{path}.
#' @param relogin Logical. Wrap each sync in
#'   \code{mx.client::mx_with_relogin()}, which catches an invalidated
#'   access token, re-logs in with the stored password on the same
#'   device_id (so an E2EE identity survives), and retries once. The
#'   refreshed config lands back in the client, so the next poll and any
#'   send use the new token. FALSE lets \code{mx_error_M_UNKNOWN_TOKEN}
#'   propagate.
#' @param e2ee Logical. Own Olm/Megolm state in the adapter, so
#'   \code{\link{chat_send}} encrypts for rooms that advertise
#'   \code{m.room.encryption} and \code{\link{chat_poll}} decrypts
#'   inbound. FALSE (the default) is the previous behaviour exactly:
#'   cleartext only, no crypto state, and \code{e2ee} stays FALSE in
#'   \code{\link{chat_capabilities}}. Requires the 'mx.crypto' package,
#'   which needs a Rust toolchain, and both \code{user_id} and
#'   \code{device_id} on the wrapped config. With it off, an encrypted
#'   room's events arrive as \code{m.room.encrypted} and are dropped
#'   unread; \code{\link{chat_poll}} says so with a message naming the
#'   room, once per room for the life of the client.
#'
#'   Three things change when it is on. The crypto state is built on
#'   first use rather than here: from \code{\link{chat_poll}} that means
#'   key publication happens after the sync, so a relogin has already
#'   replaced a rejected token, while a \code{\link{chat_send}} that runs
#'   before any poll publishes with the token it has -- the same exposure
#'   any direct send already carries, since \code{mx_with_relogin()}
#'   wraps only the sync. The sync cursor is held back until the crypto
#'   state is safe, on disk and on the client, so a sync carrying a room
#'   key is not marked consumed until that key is stored. Attachments use
#'   ciphertext uploads and encrypted file metadata with mx.client 0.3.0
#'   and mx.crypto 0.3.0 or later. Older dependencies refuse encrypted
#'   attachments before upload; \code{\link{chat_capabilities}} reports
#'   \code{files} according to the installed helpers.
#' @param crypto_store Character or NULL. Directory holding the pickled
#'   Olm account and sessions. NULL derives it from \code{app} via
#'   \code{mx.client::mx_crypto_store_dir()}, with a per-device
#'   subdirectory, so moving a config does not cost the device identity
#'   and two bots under one app namespace do not share an Olm account.
#'
#'   A Matrix device has one Olm identity for its whole life, and three
#'   things hold that. The store records the \code{(user_id, device_id)}
#'   it belongs to and refuses to open for a different one. Within a
#'   process, one device gets one context and one store, so pointing a
#'   second store at it is an error rather than a second account. And on
#'   first use the account's keys are checked against the ones the
#'   homeserver already has for that \code{device_id} -- the only one of
#'   the three that survives a restart, and so the one that catches a
#'   store swapped between runs. Log in again for a new \code{device_id}
#'   rather than re-homing an existing one.
#'
#'   That last check distinguishes three cases: no published device is a
#'   first run, a published device whose keys match is this account, and
#'   a published device that either differs or fails signature
#'   verification is an error. A \code{/keys/query} that returns a
#'   \code{failures} map is an error too, since the empty result beside
#'   it is an unanswered question rather than an absent device. It cannot
#'   see a homeserver that omits the device deliberately, which is
#'   indistinguishable from a first run without key pinning or
#'   cross-signing.
#'
#'   A Windows drive-relative \code{crypto_store} (\code{"C:store"}) is
#'   rejected. It names a directory relative to the current directory of
#'   that drive, which cannot be read here, so two such paths cannot be
#'   told apart and two stores could share one context. Pass an absolute
#'   path.
#' @param .sync Testing seam: replacement for
#'   \code{mx.client::mx_sync_update}. Leave NULL in production.
#' @param .extract Testing seam: replacement for
#'   \code{mx.client::mx_extract_text_events}. Leave NULL in production.
#' @param .send Testing seam: replacement for
#'   \code{mx.client::mx_send_text}. Leave NULL in production.
#' @param .media Testing seam: replacement for
#'   \code{mx.client::mx_send_media}. Leave NULL in production. Supplying
#'   all four seams together with \code{mx} lets poll and send run
#'   without mx.client installed; \code{chat_typing()} and
#'   \code{chat_resolve()} still require it.
#' @param .typing Testing seam: replacement for
#'   \code{mx.api::mx_typing}. Leave NULL in production. It is resolved
#'   when \code{chat_typing()} is called, not here, so a NULL seam costs
#'   nothing on installs without mx.api.
#' @param .crypto Testing seam: a named list overriding any of the
#'   adapter's four crypto operations -- \code{init}, \code{encrypted},
#'   \code{send}, \code{decrypt}. Leave NULL in production. Supplying
#'   \code{init} is what lets \code{e2ee = TRUE} be tested on a runner
#'   with neither mx.crypto nor a Rust toolchain; E2EE is the one part of
#'   this adapter with no honest way to reach a real homeserver from a
#'   test.
#' @param .save Testing seam: replacement for
#'   \code{mx.client::mx_client_save}. Leave NULL in production. Only
#'   reached on an \code{e2ee} client, which writes the sync cursor after
#'   the crypto state rather than inside the sync.
#' @param .react Testing seam: replacement for \code{mx.api::mx_react}.
#'   Leave NULL in production. Resolved when \code{chat_react()} is
#'   called, not here, so a NULL seam costs nothing on installs without
#'   mx.api.
#' @param .info Testing seam for channel info. The \code{name},
#'   \code{topic}, and \code{state} functions replace \code{mx.api}'s
#'   room name, topic, and full state readers. Leave NULL in production.
#' @param .members Testing seam: replacement for
#'   \code{mx.api::mx_room_members}. Leave NULL in production.
#' @param .join Testing seam: replacement for
#'   \code{mx.api::mx_room_join}. Leave NULL in production.
#' @param .create Testing seam: replacement for
#'   \code{mx.api::mx_room_create}. Leave NULL in production.
#' @param .leave Testing seam: replacement for
#'   \code{mx.api::mx_room_leave}. Leave NULL in production.
#' @param .invite Testing seam: replacement for
#'   \code{mx.api::mx_room_invite}. Leave NULL in production.
#' @param .state Testing seam: replacement for
#'   \code{mx.api::mx_set_state}. Leave NULL in production.
#' @param .get_state Testing seam: replacement for
#'   \code{mx.api::mx_get_state}. Leave NULL in production.
#' @param .extract_media Testing seam: replacement for
#'   \code{mx.client::mx_extract_media_events}. Leave NULL in
#'   production. Supplying it also flips
#'   \code{chat_capabilities()$attachments} on, since a seam is a media
#'   source like any other.
#' @param .download Testing seam: replacement for
#'   \code{mx.api::mx_download}. Leave NULL in production.
#' @param .channels Testing seam: replacement for
#'   \code{mx.api::mx_rooms}. Leave NULL in production.
#' @param .history Testing seam: replacement for
#'   \code{mx.api::mx_messages}. Leave NULL in production.
#' @param .pending Testing seam: replacement for \code{mx.api::mx_sync},
#'   used by \code{\link{chat_pending}} for its cursorless snapshot.
#'   Leave NULL in production.
#' @param .read Testing seam: replacement for
#'   \code{mx.api::mx_read_receipt}. Leave NULL in production.
#' @param .identity Testing seam: replacement for
#'   \code{mx.client::mx_set_displayname}. Leave NULL in production.
#' @param .avatar Testing seam: replacement for the upload-then-set
#'   pair behind \code{chat_set_identity(avatar =)}
#'   (\code{mx.api::mx_upload} and \code{mx_set_avatar_url}). Leave
#'   NULL in production.
#' @param .rich Testing seam: replacement for \code{mx.api::mx_send} on
#'   the rich-send path, and on the path of a send with \code{content}
#'   outside an encrypted room. Leave NULL in production.
#' @param .edit Testing seam: replacement for \code{mx.api::mx_send} on
#'   the edit path. Leave NULL in production.
#' @return A \code{chat_client} of class \code{chat_matrix}.
#'   \code{\link{chat_poll}} on this class returns \code{first_run} and
#'   \code{client} alongside \code{messages}, \code{cursor}, and
#'   \code{raw}. \code{first_run} is TRUE when the sync started from no
#'   cursor, so the messages are a backfill baseline rather than new
#'   traffic. \code{client} is the post-sync mx.client config, which a
#'   consumer needs whenever it drives mx.api directly (read receipts,
#'   member lookups) because a relogin may have replaced the token this
#'   poll cycle.
#' @examples
#' \dontrun{
#' # Requires mx.client and saved Matrix credentials for this application.
#' cl <- chat_matrix(app = "mybot")
#' chat_capabilities(cl)
#' chat_poll(cl, timeout = 0)
#' }
#' @export
chat_matrix <- function(app = NULL, path = NULL, save_cursor = TRUE,
                        mx = NULL, relogin = TRUE, e2ee = FALSE,
                        crypto_store = NULL, .sync = NULL, .extract = NULL,
                        .send = NULL, .media = NULL, .typing = NULL,
                        .crypto = NULL, .save = NULL, .react = NULL,
                        .info = NULL, .members = NULL, .join = NULL,
                        .create = NULL, .leave = NULL, .invite = NULL,
                        .state = NULL,
                        .get_state = NULL, .extract_media = NULL,
                        .download = NULL, .channels = NULL, .history = NULL,
                        .pending = NULL, .read = NULL, .identity = NULL,
                        .edit = NULL, .rich = NULL, .avatar = NULL) {
    seams <- list(.sync, .extract, .send, .media)
    if ((is.null(mx) || any(vapply(seams, is.null, logical(1)))) &&
        !requireNamespace("mx.client", quietly = TRUE)) {
        stop("chat_matrix() requires the 'mx.client' package. ",
             "Install it first.", call. = FALSE)
    }
    if (is.null(mx)) {
        load_app <- app %||% "chat.api"
        mx <- if (is.null(path)) {
            mx.client::mx_client_load(app = load_app)
        } else {
            mx.client::mx_client_load(app = load_app, path = path)
        }
    }
    env <- new.env(parent = emptyenv())
    env$mx <- mx
    # Crypto state lives on the same env as the client, so a consumer
    # holds one object and never touches Olm or Megolm itself. NULL when
    # e2ee is off, which is the default and is exactly the pre-existing
    # behaviour.
    # No crypto context yet, even with e2ee on. Initialization publishes
    # keys, which is an authenticated request, and the stored token may
    # already be rejected at process start. Doing it here put that upload
    # ahead of any relogin, so the constructor threw before the poll loop
    # existed and every restart repeated with the same dead token. It is
    # built on first use instead, off a config that has just worked. See
    # matrix_crypto_require().
    env$crypto <- NULL
    # The identity check runs now rather than at first use, so a config
    # that can never key a store fails while the caller is still looking
    # at the constructor.
    if (isTRUE(e2ee)) {
        matrix_crypto_identity(mx)
    }
    structure(list(env = env, app = app, save_cursor = isTRUE(save_cursor),
                   relogin = isTRUE(relogin), e2ee = isTRUE(e2ee),
                   crypto_store = crypto_store,
                   sync_fn = .sync %||% mx.client::mx_sync_update,
                   extract_fn = .extract %||% mx.client::mx_extract_text_events,
                   send_fn = .send %||% mx.client::mx_send_text,
                   media_fn = .media %||% mx.client::mx_send_media,
                   # Left unresolved, like typing_fn. The four seams above
                   # are only defaulted when their seam is NULL, and R's
                   # lazy `%||%` never forces the mx.client side when one
                   # is supplied -- which is what makes the documented
                   # four-seams-without-mx.client configuration work.
                   # Defaulting this one here forced mx.client on every
                   # client, cleartext ones included, and broke exactly
                   # that configuration. It is resolved where it is used,
                   # on the deferred-save path, which only e2ee reaches.
                   save_fn = .save,
                   typing_fn = .typing, react_fn = .react,
                   info_fn = .info, members_fn = .members, join_fn = .join,
                   create_fn = .create, leave_fn = .leave,
                   invite_fn = .invite,
                   state_fn = .state, get_state_fn = .get_state,
                   extract_media_fn = .extract_media,
                   download_fn = .download,
                   channels_fn = .channels, history_fn = .history,
                   pending_fn = .pending, read_fn = .read,
                   identity_fn = .identity, avatar_fn = .avatar,
                   edit_fn = .edit,
                   rich_fn = .rich,
                   crypto_ops = matrix_crypto_ops(.crypto)),
              class = c("chat_matrix", "chat_client"))
}

# origin_server_ts for every joined-room timeline event, keyed by event
# id. mx_extract_text_events only started carrying ts in mx.client
# 0.1.1.1's development sources, and builds on either side of that
# change share a version string, so the adapter cannot tell from the
# version whether the record will have one. Reading it off the sync the
# extractor was handed makes the timestamp right on both builds. This is
# a keyed lookup, not a second extractor: it does no msgtype filtering
# and takes whatever event ids the extractor decided to return.
matrix_event_times <- function(sync) {
    joined <- sync$rooms$join
    out <- list()
    for (room in joined) {
        for (ev in room$timeline$events) {
            if (!is.null(ev$event_id) && !is.null(ev$origin_server_ts)) {
                out[[as.character(ev$event_id)]] <- ev$origin_server_ts
            }
        }
    }
    out
}

# Every joined-room timeline event's content, keyed by event id, the
# same keyed lookup: mx_extract_text_events() keeps 6 fields of a
# message's content, and keys a sender added of its own
# (chat_send(content =)) are none of them.
matrix_event_contents <- function(sync) {
    out <- list()
    for (room in sync$rooms$join %||% list()) {
        for (ev in room$timeline$events %||% list()) {
            if (!is.null(ev$event_id) && is.list(ev$content)) {
                out[[as.character(ev$event_id)]] <- ev$content
            }
        }
    }
    out
}

# A cleartext record, text or media, as a message's raw, with its event's
# whole content in raw$content. A decrypted record has content already
# (mx.client keeps the decrypted payload's), and history's raw is the
# event itself, so raw$content reads the same for all of them.
matrix_raw_with_content <- function(record, contents) {
    if (is.null(record$content)) {
        record$content <- contents[[as.character(record$event_id)]]
    }
    record
}

# An event's time, from its origin_server_ts in milliseconds; NA when
# unknown.
matrix_ts <- function(ms) {
    if (is.null(ms)) {
        return(as.POSIXct(NA))
    }
    as.POSIXct(ms / 1000, origin = "1970-01-01")
}

# A decrypted record as a chat_message, the same from chat_poll() and
# chat_history(). NULL for one that is not a message: mx.client hands
# back every decrypted room event (a key, a ring notification, a
# reaction), and those have no body; a chat_message with an empty body
# is what a consumer trips over.
matrix_decrypted_message <- function(d, ms, self_id) {
    if (!is.character(d$body) || length(d$body) != 1L) {
        return(NULL)
    }
    chat_message(id = as.character(d$event_id),
                 channel = as.character(d$room_id),
                 sender = as.character(d$sender),
                 body = as.character(d$body), ts = matrix_ts(ms),
                 thread = matrix_thread_root(d$relates_to),
                 markup = "plain", kind = matrix_kind(d$msgtype),
                 self = isTRUE(d$is_self),
                 mentions = unlist(d$mentions, use.names = FALSE),
                 encrypted = TRUE,
                 sender_verified = isTRUE(d$sender_verified),
                 attachments = matrix_decrypted_attachments(d, self_id),
                 raw = d)
}

# A cleartext media record as a chat_message, the same from chat_poll()
# and chat_history(). A picture is its own m.room.message event on
# Matrix, so it becomes its own chat_message carrying one attachment --
# the same shape chat_send() produces outbound, where each file is sent
# as a separate event. `contents` holds the events' content by id.
matrix_media_message <- function(a, ms, contents) {
    name <- a$filename %||% a$body
    chat_message(id = as.character(a$event_id),
                 channel = as.character(a$room_id),
                 sender = as.character(a$sender),
                 # The body is the filename Matrix ships as the event's
                 # text fallback. Kept, because it is what a client that
                 # cannot render the picture shows, and what a consumer
                 # writing a transcript has to write.
                 body = as.character(a$body %||% ""), ts = matrix_ts(ms),
                 thread = matrix_thread_root(a$relates_to),
                 markup = "plain", kind = "message",
                 self = isTRUE(a$is_self),
                 mentions = unlist(a$mentions, use.names = FALSE),
                 encrypted = isTRUE(a$encrypted),
                 attachments = list(chat_attachment(
                         id = as.character(a$url),
                         name = if (is.null(name)) NA_character_ else
                         as.character(name),
                         mime = a$mime %||% NA_character_,
                         bytes = if (is.null(a$size)) NA_integer_ else
                         as.integer(a$size),
                         url = as.character(a$url),
                         sha256 = a$sha256 %||% NA_character_,
                         raw = a)),
                 raw = matrix_raw_with_content(a, contents))
}

# Each timeline event's position in the sync, by event id. Walks the same
# structure matrix_event_times() does, and for the same reason: it is the
# only place the homeserver's own ordering survives, since the cleartext
# extractor and the decrypt step each return their own events and neither
# knows about the other's.
#
# Not origin_server_ts. Two events in one room can share a millisecond,
# and a homeserver's clock is not the ordering the room agreed on.
matrix_event_order <- function(sync) {
    out <- list()
    i <- 0L
    for (room in sync$rooms$join %||% list()) {
        for (ev in room$timeline$events %||% list()) {
            i <- i + 1L
            if (!is.null(ev$event_id)) {
                out[[as.character(ev$event_id)]] <- i
            }
        }
    }
    out
}

# The sync's reactions, as contract records, in the homeserver's order.
#
# Empty when the extractor seam is in play but predates the reaction
# extractor: mx.client gained mx_extract_reactions() in 0.2.0.3, and a
# client built against an older one should report no reactions rather
# than fail every poll. chat_capabilities()$reaction_events says the same
# thing, so the two cannot disagree.
matrix_reactions <- function(client, sync, positions) {
    if (!matrix_reactions_available()) {
        return(list())
    }
    recs <- mx.client::mx_extract_reactions(sync,
        self_id = client$env$mx$user_id)
    out <- lapply(recs, function(r) {
        ms <- r$ts
        chat_reaction(id = r$event_id,
                      channel = as.character(r$room_id),
                      sender = as.character(r$sender),
                      target = as.character(r$target_event_id),
                      key = as.character(r$key),
                      ts = if (is.null(ms)) as.POSIXct(NA) else
                      as.POSIXct(ms / 1000, origin = "1970-01-01"),
                      self = isTRUE(r$is_self), raw = r)
    })
    matrix_order_by_position(out, positions)
}

matrix_reactions_available <- function() {
    requireNamespace("mx.client", quietly = TRUE) &&
    "mx_extract_reactions" %in% getNamespaceExports("mx.client")
}

# Whether the installed mx.client can send into a thread. Probed rather
# than assumed: mx_send_text() grew `thread` in 0.2.0.5, and against an
# older one passing it is an unused-argument error on an ordinary
# reply. Reporting the capability off what is installed lets a consumer
# gate instead of discovering it mid-conversation.
matrix_threads_available <- function() {
    requireNamespace("mx.client", quietly = TRUE) &&
    "thread" %in% names(formals(mx.client::mx_send_text))
}

# The sync's media events, as extractor records. Empty on an mx.client
# with no media extractor, and empty rather than an error when the
# extractor throws: a malformed media event must not cost the poll its
# text messages, which are the traffic the room is actually having.
matrix_media_records <- function(client, sync, self_id) {
    # Forced here, outside the tryCatch, so a caller that cannot supply
    # one is an error rather than a room with no pictures in it. R hands
    # the argument to the seam as a promise, and a seam double that
    # ignores it never forces it: the first version of this passed an
    # undefined `self_id` and every seamed test agreed there was no
    # problem.
    force(self_id)
    fn <- client$extract_media_fn
    if (is.null(fn)) {
        if (!matrix_media_available()) {
            return(list())
        }
        fn <- mx.client::mx_extract_media_events
    }
    tryCatch(fn(sync, self_id), error = function(e) {
        message("chat.api: media extraction failed: ", conditionMessage(e))
        list()
    })
}

# Whether the installed mx.client can report inbound media. Probed for
# the same reason threads are: mx_extract_media_events() arrived in
# 0.2.0.6, and on an older build the poll has no source for media at
# all. A consumer reads the capability rather than discovering that
# every image in a room is invisible.
matrix_media_available <- function() {
    requireNamespace("mx.client", quietly = TRUE) &&
    "mx_extract_media_events" %in% getNamespaceExports("mx.client")
}

# What chat_capabilities() reports. A supplied seam is a media source
# too, so a client built with one reports media on a runner where
# mx.client is not installed at all -- the configuration the seamed
# tests run in, and the one that would otherwise have the capability
# disagreeing with the poll sitting right next to it.
matrix_media_capable <- function(client) {
    !is.null(client$extract_media_fn) || matrix_media_available()
}

# The sync's pending invites, as contract records.
#
# mx_extract_invite_records() carries the inviter, which is the whole of
# whether an invite should be accepted -- and NA when the stripped state
# does not say, which a consumer has to be able to tell from a sender it
# simply does not trust. Passed through unchanged for that reason.
matrix_invites <- function(client, sync) {
    if (!matrix_invites_available()) {
        return(list())
    }
    recs <- mx.client::mx_extract_invite_records(sync,
        self_id = client$env$mx$user_id)
    lapply(recs, function(r) {
        chat_invite(channel = as.character(r$room_id), inviter = r$inviter,
                    raw = r)
    })
}

matrix_invites_available <- function() {
    requireNamespace("mx.client", quietly = TRUE) &&
    "mx_extract_invite_records" %in% getNamespaceExports("mx.client")
}

# A client without e2ee in an encrypted room gets m.room.encrypted
# events it cannot read, and the text extractor skips them. Nothing in
# the poll said so, and the silence read as a dead bot: it had joined
# the room, and every message after that vanished without a line in its
# log. One message per room for the life of the client, in the log the
# operator is already reading; the fix is e2ee = TRUE. An e2ee client
# decrypts these events instead and never raises it.
matrix_notice_encrypted <- function(client, sync) {
    if (isTRUE(client$e2ee)) {
        return(invisible(character()))
    }
    noticed <- client$env$encrypted_noticed %||% character()
    fresh <- character()
    joined <- sync$rooms$join
    for (rid in setdiff(names(joined), noticed)) {
        types <- vapply(joined[[rid]]$timeline$events,
                        function(ev) as.character(ev$type %||% ""), "")
        if ("m.room.encrypted" %in% types) {
            fresh <- c(fresh, rid)
        }
    }
    for (rid in fresh) {
        message("chat.api: room ", rid, " is encrypted and this client has ",
                "no e2ee; its messages are dropped")
    }
    client$env$encrypted_noticed <- c(noticed, fresh)
    invisible(fresh)
}

# Sort messages or reactions into sync order, by their own event id.
# Unpositioned events keep their arrival order at the end rather than
# being dropped or interleaved by guesswork, and the tie-break on index
# makes the result deterministic either way.
matrix_order_by_position <- function(records, positions) {
    if (length(records) < 2L) {
        return(records)
    }
    pos <- vapply(records, function(r) {
        p <- positions[[as.character(r$id)]]
        if (is.null(p)) Inf else as.numeric(p)
    }, numeric(1))
    records[order(pos, seq_along(pos))]
}

# Matrix msgtype -> the contract's kind vocabulary. chat_send maps the
# same pair in the other direction, so a message that makes a round trip
# keeps its kind. Leaving m.text on the record would make every Matrix
# message fail a cross-adapter `kind == "message"` filter that Slack,
# IRC, and loopback traffic passes.
matrix_kind <- function(msgtype) {
    switch(msgtype %||% "m.text", m.notice = "notice", m.emote = "emote",
           "message")
}

# The thread root an event belongs to, from its m.relates_to, or NULL.
#
# Only rel_type "m.thread" counts. A rich reply carries an
# m.in_reply_to with no rel_type, and reading that as a thread would
# report every quoted reply in a room as one -- chat_message has no
# reply_to slot to tell them apart afterwards, so the distinction has
# to be made here. An edit (m.replace) is not a thread either.
#
# A threaded message also carries an m.in_reply_to inside the same
# block as its reply fallback, which is why this reads rel_type and
# not the presence of a relation.
matrix_thread_root <- function(relates_to) {
    if (!is.list(relates_to) ||
        !identical(relates_to$rel_type %||% "", "m.thread")) {
        return(NULL)
    }
    root <- relates_to$event_id
    if (is.null(root) || !length(root) || !nzchar(as.character(root)[[1L]])) {
        return(NULL)
    }
    as.character(root)[[1L]]
}

# The same mapping, but NA rather than "message" for a msgtype the
# contract has no word for. chat_poll() can afford the lenient version:
# its extractor has already filtered to the msgtypes it was asked for.
# chat_history() reads the timeline raw, so an m.image would otherwise
# arrive as a "message" whose body is a filename.
matrix_kind_strict <- function(msgtype) {
    if (!is.character(msgtype) || length(msgtype) != 1L || is.na(msgtype)) {
        return(NA_character_)
    }
    unname(c(m.text = "message", m.notice = "notice", m.emote = "emote")[msgtype])
}

# chat_poll's `...` reaches mx_sync_update, so a caller can pass a
# server-side `filter` or an explicit `path`. chat_send's reaches
# mx_send_text, whose `mentions` argument is the only way to emit an
# m.mentions user_ids list -- the field modern clients key their push
# rules off, so without it a bot's reply never highlights anyone.
#' @export
chat_poll.chat_matrix <- function(client, since = NULL, timeout = NULL, ...) {
    if (!is.null(since)) {
        client$env$mx$sync_token <- since
    }
    # With E2EE on the cursor is written after the crypto state, not
    # inside the sync. mx_sync_update(save = TRUE) commits the advanced
    # token before anything parses the response, which is what makes a
    # malformed event survivable -- crash, restart, resume past it. But a
    # sync carrying a room key is only consumed once that key is on disk,
    # and a crash between the two loses it permanently: the key is never
    # re-sent, so every later message in that room is undecryptable.
    #
    # So the poison-pill protection is traded for durability, and only on
    # e2ee clients. What is left in the window is one sync's worth of
    # replay, which is idempotent -- room keys and Megolm sessions are
    # keyed by session id.
    defer_save <- isTRUE(client$e2ee) && isTRUE(client$save_cursor)
    do_sync <- function(mx) {
        client$sync_fn(mx, timeout = as.integer((timeout %||% 0) * 1000),
                       save = isTRUE(client$save_cursor) && !defer_save,
                       app = client$app, ...)
    }
    # The relogin wrapper hands the retry a re-authenticated config, so
    # the sync has to run off whatever config it is given rather than
    # reaching back into client$env$mx. Wiring it the other way round
    # retries with the token the homeserver just rejected and the second
    # rejection escapes the handler that would have caught it.
    res <- if (client$relogin &&
        requireNamespace("mx.client", quietly = TRUE)) {
        mx.client::mx_with_relogin(client$env$mx, do_sync)
    } else {
        do_sync(client$env$mx)
    }
    # On an e2ee client the advanced cursor is held back until the crypto
    # state is safe, in memory as well as on disk. Keeping the cursor off
    # disk but live on the client only moves the skip: a caller that
    # catches the decrypt error and polls the same client again resumes
    # from the token the failed sync produced, and the room keys in it are
    # gone for good. The refreshed credentials are kept either way -- a
    # relogin is not what makes a sync consumed.
    if (isTRUE(client$e2ee)) {
        held <- res$client
        held$sync_token <- client$env$mx$sync_token
        client$env$mx <- held
    } else {
        client$env$mx <- res$client
    }

    # Crypto runs before the cursor is committed and after the sync has
    # succeeded: after, so a relogin has already replaced a rejected token
    # and initialization publishes keys with one that works; before, so a
    # sync whose room keys did not reach disk is not marked consumed.
    #
    # Errors propagate. mx.client already skips an individual event it has
    # no Megolm session for, so a throw here is the other kind of failure
    # -- to-device processing, or the session save itself -- and swallowing
    # it while keeping the advanced cursor acknowledged a sync whose keys
    # were lost.
    dec <- list()
    if (isTRUE(client$e2ee)) {
        crypto <- matrix_crypto_require(client)
        dec <- client$crypto_ops$decrypt(crypto, res$sync, client$env$mx)
        if (defer_save) {
            save_fn <- client$save_fn %||% mx.client::mx_client_save
            res$client <- save_fn(res$client, app = client$app)
        }
        # Nothing above threw, so the sync is consumed and its cursor
        # becomes the live one.
        client$env$mx <- res$client
    }
    matrix_notice_encrypted(client, res$sync)

    event_ts <- matrix_event_times(res$sync)
    event_pos <- matrix_event_order(res$sync)
    event_content <- matrix_event_contents(res$sync)
    recs <- client$extract_fn(res$sync, self_id = res$client$user_id)
    messages <- lapply(recs, function(r) {
        # ts is the event's own origin_server_ts, from the record when
        # the extractor carries one and from the sync when it does not.
        # An unknown time stays NA: stamping Sys.time() would make a
        # restart's backfill look like it all arrived at once, and no
        # consumer sorting or windowing by ts could tell.
        ms <- r$ts %||% event_ts[[as.character(r$event_id)]]
        ts <- if (is.null(ms)) {
            as.POSIXct(NA)
        } else {
            as.POSIXct(ms / 1000, origin = "1970-01-01")
        }
        chat_message(id = as.character(r$event_id),
                     channel = as.character(r$room_id),
                     sender = as.character(r$sender),
                     body = as.character(r$body), ts = ts,
                     thread = matrix_thread_root(r$relates_to),
                     markup = "plain", kind = matrix_kind(r$msgtype),
                     self = isTRUE(r$is_self),
                     mentions = unlist(r$mentions, use.names = FALSE),
                     raw = matrix_raw_with_content(r, event_content))
    })
    # Decrypted traffic folds in alongside the cleartext, in the same
    # chat_message shape, so a consumer cannot tell which arrived
    # encrypted except by reading $encrypted. That is the whole point of
    # owning crypto here: corteza used to run its own decrypt off $raw and
    # concatenate the results itself.
    for (d in dec) {
        ms <- d$ts %||% event_ts[[as.character(d$event_id)]]
        m <- matrix_decrypted_message(d, ms, res$client$user_id)
        if (!is.null(m)) {
            messages[[length(messages) + 1L]] <- m
        }
    }
    # Inbound media. The text extractor filters to text msgtypes, so
    # without this pass an image is not merely unreadable, it is
    # invisible: nothing in the room's traffic says a picture was ever
    # sent.
    for (a in matrix_media_records(client, res$sync, res$client$user_id)) {
        ms <- a$ts %||% event_ts[[as.character(a$event_id)]]
        messages[[length(messages) + 1L]] <- matrix_media_message(a, ms,
            event_content)
    }
    # Back into the order the homeserver sent them. Appending the
    # decrypted events put every one of them after every cleartext one,
    # so an encrypted message followed by a plain reply came out
    # backwards -- which reorders a room's commands against the messages
    # they act on. Anything the sync did not position sorts last, in the
    # order it arrived.
    messages <- matrix_order_by_position(messages, event_pos)
    # first_run says the sync ran without a stored cursor, so these
    # messages are the homeserver's backfill baseline, not new traffic.
    # A consumer that drops it replays its whole history as fresh mail
    # every restart, so it has to survive the trip out of the adapter.
    #
    # client is the post-sync config. A relogin can have replaced the
    # token mid-poll, and a consumer that keeps driving mx.api off its
    # own pre-poll copy would spend the rest of the cycle authenticating
    # with the token the homeserver just rejected.
    #
    # raw is the untouched sync response, kept as an escape hatch for
    # whatever the contract still does not model. Nothing this adapter
    # reports needs it any more: messages, reactions and invites are all
    # records.
    #
    # reactions and invites follow messages exactly: returned on a first
    # run too, with first_run left to say what they are. A consumer that
    # acts on either has the same backfill problem it has with messages
    # and solves it the same way -- what it must not have to learn is
    # that one of the three lists plays by a different rule.
    # No `client`. The post-sync config used to be handed back so a
    # consumer could keep driving mx.api with a token this poll may have
    # rotated. That made the consumer the owner of a credential the
    # adapter had already refreshed in place, and the two stayed in step
    # only because both wrote the same file. Everything that needed it
    # is a verb now, and the refreshed config is on `client$env$mx`
    # where the next call will find it.
    list(messages = messages, cursor = client$env$mx$sync_token,
         first_run = isTRUE(res$first_run),
         reactions = matrix_reactions(client, res$sync, event_pos),
         invites = matrix_invites(client, res$sync),
         raw = res$sync)
}

#' @export
chat_send.chat_matrix <- function(client, channel, text,
                                  markup = c("plain", "markdown"),
                                  thread = NULL, reply_to = NULL,
                                  identity = NULL, files = NULL,
                                  kind = "message", notify = TRUE,
                                  rich = NULL, content = NULL, ...) {
    markup <- match.arg(markup)
    # Checked before anything is uploaded, like the encryption question
    # below: a refused key must not leave the files posted already.
    content <- chat_content_keys(content)
    # Resolved before anything is uploaded or posted. The encryption
    # question used to be asked after the attachment loop had already run,
    # which put the files on the homeserver in the clear before the text
    # took the Megolm path -- and an attachment-only send never asked at
    # all.
    crypto <- matrix_crypto_require(client)
    encrypted <- !is.null(crypto) &&
    client$crypto_ops$encrypted(crypto, client$env$mx, channel)
    if (encrypted && !is.null(thread)) {
        # Refused rather than dropped, which is the bargain files gets
        # and rich does not. crypto_ops$send() has nowhere to put a
        # relation, so the message would arrive -- in the room's main
        # timeline instead of the thread it answers. That is a routing
        # failure, not lost decoration: the reply lands where nobody is
        # looking, and a consumer keying state off the thread never sees
        # it again. chat_capabilities()$threads is FALSE on an e2ee
        # client so a caller can know beforehand.
        stop("chat.api: cannot send into a thread in the encrypted room ",
             channel, ". The encrypted send path carries no m.relates_to, ",
             "so the reply would leave the thread. Check ",
             "chat_capabilities()$threads.", call. = FALSE)
    }
    if (encrypted && !is.null(files) && !matrix_attachment_crypto_available()) {
        stop("chat.api: cannot send attachments to the encrypted room ",
             channel, "; install mx.client >= 0.3.0 and mx.crypto >= 0.3.0.",
             call. = FALSE)
    }
    media_ids <- character()
    if (!is.null(files)) {
        for (f in files) {
            if (encrypted) {
                content <- mx.client::mx_upload_encrypted(client$env$mx, f)
                event <- client$crypto_ops$send(crypto, client$env$mx, channel,
                    content$body, msgtype = content$msgtype,
                    extra = content[c("file", "info")])
            } else {
                event <- client$media_fn(client$env$mx, f, room = channel)
            }
            media_ids <- c(media_ids, as.character(event))
        }
    }
    msgtype <- matrix_msgtype(kind)
    # An attachment-only send is the uploads and nothing else. Matrix
    # accepts an empty body and clients render it as a blank bubble, so
    # posting one after every file leaves visible litter in the room.
    #
    # Every event this call created comes back, media first, in the order
    # they were sent. A caller that only sees the text event treats each
    # attachment's echo as somebody else's message: corteza recognizes
    # its own traffic by event id.
    if (!length(media_ids) || any(nzchar(text))) {
        # markup and mentions carry through: the encrypted branch builds
        # the same m.room.message content the cleartext one does, so a
        # markdown send renders the same either way. Only the envelope
        # differs.
        if (encrypted) {
            # rich is dropped here rather than refused. crypto_ops$send()
            # takes text, msgtype, markdown and mentions, and builds its
            # own HTML from the markdown -- there is nowhere in that
            # shape for a caller's fragment. The text still arrives, and
            # chat_capabilities()$rich_markup is empty on an e2ee client
            # so a consumer can know beforehand.
            args <- list(crypto, client$env$mx, channel, text,
                         msgtype = msgtype,
                         markdown = identical(markup, "markdown"),
                         mentions = list(...)$mentions)
            # A caller's keys go in as extra content, which the Megolm
            # path encrypts with the rest. Named only when there are
            # some, so a crypto seam without the argument still sends.
            if (!is.null(content)) {
                args$extra <- content
            }
            event <- do.call(client$crypto_ops$send, args)
            return(invisible(c(media_ids, as.character(event))))
        }
        if (!is.null(content)) {
            event <- matrix_send_content(client, channel, text, msgtype,
                content, rich = rich,
                markdown = identical(markup, "markdown"),
                mentions = list(...)$mentions,
                thread = thread)
            return(invisible(c(media_ids, as.character(event))))
        }
        if (!is.null(rich)) {
            # A different function, because mx_send_text() renders its
            # own HTML from markdown and has no argument for a supplied
            # one. mx_send() takes the content wholesale.
            event <- matrix_send_rich(client, channel, text, rich, msgtype,
                                      thread = thread)
            return(invisible(c(media_ids, as.character(event))))
        }
        # thread is passed only when there is one. An mx.client older
        # than 0.2.0.5 has no such argument, and naming it unconditionally
        # would turn every ordinary reply into an unused-argument error
        # on installs that never send into a thread at all.
        args <- list(client$env$mx, text, room = channel, msgtype = msgtype,
                     markdown = identical(markup, "markdown"), ...)
        if (!is.null(thread)) {
            args$thread <- thread
        }
        event <- do.call(client$send_fn, args)
        return(invisible(c(media_ids, as.character(event))))
    }
    invisible(media_ids)
}

#' @param timeout Seconds the typing indicator should stand before the
#'   homeserver clears it, for \code{on = TRUE}. Seconds, not
#'   milliseconds: \code{chat_poll()} takes seconds too, and the adapter
#'   converts at the mx.api boundary. A caller running a slow model
#'   turn wants a long one (say 120) and an explicit
#'   \code{on = FALSE} when the turn ends.
#' @rdname chat_typing
#' @export
chat_typing.chat_matrix <- function(client, channel, on = TRUE, timeout = 30,
                                    ...) {
    ok <- tryCatch({
        # mx.api wants a session, not the client config
        sess <- mx.client::mx_client_session(client$env$mx)
        typing_fn <- client$typing_fn %||% mx.api::mx_typing
        typing_fn(sess, channel, typing = isTRUE(on),
                  timeout = as.integer((timeout %||% 30) * 1000))
        TRUE
    }, error = function(e) FALSE)
    invisible(ok)
}

#' @export
chat_react.chat_matrix <- function(client, channel, message_id, key, ...) {
    # Errors propagate, unlike chat_typing()'s. A dropped typing
    # indicator costs nothing; a dropped reaction is an acknowledgement
    # the sender believes it made and no one can see.
    react_fn <- client$react_fn %||% mx.api::mx_react
    sess <- mx.client::mx_client_session(client$env$mx)
    invisible(react_fn(sess, channel, message_id, key))
}

#' @export
chat_channel_info.chat_matrix <- function(client, channel, ..., audience = FALSE) {
    s <- mx.client::mx_client_session(client$env$mx)
    if (isTRUE(audience)) {
        state_fn <- client$info_fn[["state"]] %||% mx.api::mx_room_state
        return(matrix_audience_info(state_fn(s, channel), channel))
    }
    info <- client$info_fn %||% list(name = mx.api::mx_room_name,
                                     topic = mx.api::mx_room_topic)
    # A room with neither is the ordinary case for a direct message, and
    # mx.api raises M_NOT_FOUND for an absent state event. That is the
    # answer "there is none", not a failure, so it becomes NULL -- which
    # is what the contract says a missing field means. A room the client
    # cannot reach at all fails earlier, in mx_client_session().
    absent <- function(f) {
        v <- tryCatch(f(s, channel), error = function(e) NULL)
        if (is.null(v) || !length(v) || !nzchar(v[[1L]])) {
            NULL
        } else {
            as.character(v)[[1L]]
        }
    }
    list(id = channel, name = absent(info$name), topic = absent(info$topic))
}

#' @export
chat_join.chat_matrix <- function(client, channel, ...) {
    # Errors propagate. A join that quietly failed leaves the caller
    # believing it is in a room it will never hear a word from, which is
    # indistinguishable from an idle room.
    sess <- mx.client::mx_client_session(client$env$mx)
    join_fn <- client$join_fn %||% mx.api::mx_room_join
    invisible(as.character(join_fn(sess, channel)))
}

#' @export
chat_channel_create.chat_matrix <- function(client, name, ...) {
    # Errors propagate, chat_join()'s reasoning: a creation that
    # quietly failed leaves the caller sending into a room that does
    # not exist.
    sess <- mx.client::mx_client_session(client$env$mx)
    create_fn <- client$create_fn %||% mx.api::mx_room_create
    invisible(as.character(create_fn(sess, name = name, ...)))
}

#' @export
chat_leave.chat_matrix <- function(client, channel, ...) {
    # Errors propagate: a leave that quietly failed keeps delivering a
    # room the caller believes it has left.
    sess <- mx.client::mx_client_session(client$env$mx)
    leave_fn <- client$leave_fn %||% mx.api::mx_room_leave
    leave_fn(sess, channel)
    invisible(channel)
}

#' @export
chat_channel_invite.chat_matrix <- function(client, channel, user, ...) {
    # Errors propagate: an invitation that quietly failed leaves the
    # caller believing someone can see a room they cannot.
    sess <- mx.client::mx_client_session(client$env$mx)
    invite_fn <- client$invite_fn %||% mx.api::mx_room_invite
    invite_fn(sess, channel, user)
    invisible(channel)
}

#' @export
chat_download.chat_matrix <- function(client, attachment, dest = NULL, ...) {
    dest <- attachment_dest(attachment, dest)
    if (isTRUE(attachment$raw$encrypted)) {
        if (!matrix_attachment_crypto_available()) {
            stop("chat.api: cannot decrypt media; install mx.client >= 0.3.0 ",
                 "and mx.crypto >= 0.3.0", call. = FALSE)
        }
        return(mx.client::mx_download_encrypted(client$env$mx,
                                                attachment$raw$file, dest))
    }
    url <- attachment$url
    if (!is.character(url) || length(url) != 1L || is.na(url) || !nzchar(url)) {
        stop("chat.api: attachment ", attachment$id,
             " names no content to fetch.", call. = FALSE)
    }
    # Errors propagate, chat_react()'s reasoning: a fetch that quietly
    # failed leaves the caller pointing at a path with no bytes.
    sess <- mx.client::mx_client_session(client$env$mx)
    download_fn <- client$download_fn %||% mx.api::mx_download
    download_fn(sess, url, dest)
    invisible(dest)
}

#' @export
chat_get_state.chat_matrix <- function(client, channel, type, state_key = "",
                                       ...) {
    # mx_get_state() already answers NULL for state that is not set,
    # which is this generic's contract, so no error is absorbed here: a
    # homeserver that cannot be reached still propagates.
    sess <- mx.client::mx_client_session(client$env$mx)
    state_fn <- client$get_state_fn %||% mx.api::mx_get_state
    state_fn(sess, channel, type, state_key = state_key)
}

#' @export
chat_set_state.chat_matrix <- function(client, channel, type, content,
                                       state_key = "", ...) {
    # Errors propagate, chat_react()'s reasoning: a state write that
    # quietly failed leaves a marker the caller believes is set and no
    # reader will ever see.
    sess <- mx.client::mx_client_session(client$env$mx)
    state_fn <- client$state_fn %||% mx.api::mx_set_state
    invisible(as.character(state_fn(sess, channel, type, content,
                                    state_key = state_key)))
}

#' @export
chat_members.chat_matrix <- function(client, channel, ...) {
    # Errors propagate. An empty room and an unanswerable question are
    # different things, and character() has to mean only the first.
    sess <- mx.client::mx_client_session(client$env$mx)
    members_fn <- client$members_fn %||% mx.api::mx_room_members
    as.character(members_fn(sess, channel))
}

#' @export
chat_resolve.chat_matrix <- function(client, name, ...) {
    mx.client::mx_resolve_room(client$env$mx, name)
}

#' @export
chat_capabilities.chat_matrix <- function(client, ...) {
    # thread_replies is TRUE: mx_extract_text_events() carries the
    # event's m.relates_to, and chat_poll maps a real m.thread rel_type
    # onto chat_message$thread. Only that rel_type counts -- a rich
    # reply's m.in_reply_to is deliberately not read as a thread,
    # because chat_message has no reply_to slot to tell the two apart
    # downstream. Unconditional, because reading a relation needs
    # nothing of the installed mx.client but the field, absent on none
    # this package supports.
    #
    # threads (the send side) is conditional twice over. It needs an
    # mx.client that can attach the relation, which is 0.2.0.5 and
    # later; and it is FALSE on an e2ee client, where the encrypted
    # send path has nowhere to put an m.relates_to and chat_send()
    # refuses a threaded send rather than posting it to the room's
    # main timeline.
    #
    # Every flag here answers "can this adapter do it", not "can Matrix
    # do it". Matrix has reactions and E2EE; this adapter reaches
    # neither, and a mixed list is worse than a conservative one because
    # a consumer cannot tell which reading a given flag was written
    # under.
    #
    # reactions and reaction_events are both TRUE: mx.api::mx_react()
    # places one and mx.client::mx_extract_reactions() reports the rest.
    # reaction_events tracks what is actually installed rather than
    # asserting it, because an mx.client older than 0.2.0.3 has no
    # reaction extractor and chat_poll would report an empty list forever
    # while the flag said otherwise.
    #
    # e2ee answers for this client, not for Matrix and not for the
    # installed packages: it is TRUE when this client was built with
    # e2ee = TRUE, which is what routes sends through mx_send_encrypted
    # and decrypts inbound. Reporting TRUE off an installed mx.crypto
    # would invite a consumer to hand a secret to a client that PUTs it in
    # the clear. It reads the setting rather than the crypto context
    # because the context is built on first use, and a capability that
    # flipped after the first poll would be worse than either answer.
    #
    # Encrypted files require both the attachment primitive and upload
    # helper. Older optional packages retain the fail-closed refusal.
    list(threads = matrix_threads_available() && !isTRUE(client$e2ee),
         thread_replies = TRUE,
         # An edit works encrypted too: the Megolm path carries the
         # relation and m.new_content inside the ciphertext, so the
         # replacement text stays off the homeserver.
         edits = TRUE,
         reactions = TRUE, reaction_events = matrix_reactions_available(),
         channel_info = TRUE, members = TRUE,
         invites = matrix_invites_available(), join = TRUE, whoami = TRUE,
         channels = TRUE, history = TRUE,
         pending = matrix_invites_available(), mark_read = TRUE,
         set_identity = TRUE, avatar = TRUE, relogin = TRUE,
         channel_create = TRUE, leave = TRUE, channel_invite = TRUE,
         set_state = TRUE,
         files = !isTRUE(client$e2ee) || matrix_attachment_crypto_available(),
         # attachments tracks the installed mx.client, the way
         # reaction_events does: mx_extract_media_events() arrived in
         # 0.2.0.6, and on an older build the poll has no source for
         # media at all. It covers both halves of inbound media --
         # media messages come back out of chat_poll(), and
         # chat_download() fetches their bytes.
         #
         # Events remain visible with older dependencies; fetching encrypted
         # bytes requires matrix_attachment_crypto_available().
         attachments = matrix_media_capable(client),
         typing = TRUE, e2ee = isTRUE(client$e2ee),
         identity_override = FALSE, user_identity = FALSE,
         # Empty on an e2ee client: the Megolm path builds its own HTML
         # from markdown and has nowhere to put a supplied fragment.
         rich_markup = if (isTRUE(client$e2ee)) character() else "html",
         markup_dialects = c("plain", "markdown"),
         max_message_bytes = NA_integer_)
}

#' @export
chat_whoami.chat_matrix <- function(client, ...) {
    mx <- client$env$mx
    id <- mx$user_id
    if (!is.character(id) || length(id) != 1L || !nzchar(id)) {
        stop("chat.api: this Matrix client has no user_id. ",
             "Log in with mx.client before asking who it is.", call. = FALSE)
    }
    # raw carries the identity, not the config it came from. That config
    # holds an access token and possibly a password, and an identity
    # record is exactly the kind of thing a consumer prints into a log.
    chat_identity(id, display = mx$displayname %||% NA_character_,
                  raw = list(user_id = id, device_id = mx$device_id))
}

# Everything between the leading sigil and the first colon:
# "@bot:example.org" -> "bot". "" for anything not shaped like a user id,
# which the caller must read as "no localpart to match on" rather than
# building an empty pattern that matches everywhere.
matrix_localpart <- function(id) {
    if (!grepl("^@[^:]+:", id)) {
        return("")
    }
    sub(":.*$", "", sub("^@", "", id))
}

# The characters a Matrix localpart may contain, per the identifier
# grammar. Used as a negative lookahead so "@bot" does not match inside
# "@bot2" or "@bot.deploy", both of which are somebody else.
MATRIX_LOCALPART_CHARS <- "a-z0-9._=/+-"

#' @export
chat_addressed.chat_matrix <- function(client, message, ...) {
    id <- chat_whoami(client)$id
    if (identity_mentioned(id, message)) {
        return(TRUE)
    }
    body <- message$body %||% ""
    if (!nzchar(body)) {
        return(FALSE)
    }
    # The full user id, spelled out. A rich mention renders as a pill
    # whose plain-text fallback is usually the display name, so this is
    # for the person who typed the id instead of clicking a completion.
    if (grepl(id, body, fixed = TRUE)) {
        return(TRUE)
    }
    localpart <- matrix_localpart(id)
    if (!nzchar(localpart)) {
        return(FALSE)
    }
    # "@bot" as a whole word. The lookahead is what \\b would be if \\b
    # knew about Matrix: a localpart may contain "." and "-", so \\b ends
    # the word early and "@bot.deploy" matches "@bot" -- the wrong bot
    # answers, and the right one never sees it.
    grepl(sprintf("@%s(?![%s])", escape_rx(localpart), MATRIX_LOCALPART_CHARS),
          body, perl = TRUE, ignore.case = TRUE)
}

`%||%` <- function(a, b) {
    if (is.null(a)) {
        b
    } else {
        a
    }
}

# mx.client is a Suggests, and the config lifecycle has no seams: unlike
# poll and send, there is nothing to fake -- these functions exist to
# touch a real file and a real homeserver.
matrix_require_client <- function(what) {
    if (!requireNamespace("mx.client", quietly = TRUE)) {
        stop(what, "() requires the 'mx.client' package. Install it first.",
             call. = FALSE)
    }
    invisible(TRUE)
}

#' @export
chat_channels.chat_matrix <- function(client, ...) {
    # Built before the call, not inside it. R would otherwise hand the
    # seam a promise, and a seam that ignores its session argument --
    # every test double here does -- never forces it. That makes a
    # config too broken to build a session from look fine under test and
    # fail only in production, where the real mx.api function reads it.
    sess <- mx.client::mx_client_session(client$env$mx)
    fn <- client$channels_fn %||% mx.api::mx_rooms
    as.character(fn(sess))
}

# The page's encrypted messages, decrypted, by event id. Empty on a
# client without E2EE. A page that cannot be decrypted is reported and
# read for its cleartext: history is context, and an encrypted event this
# device holds no key for stays unread either way, as it does in a poll.
matrix_history_decrypt <- function(client, page) {
    if (!isTRUE(client$e2ee)) {
        return(list())
    }
    dec <- tryCatch({
        crypto <- matrix_crypto_require(client)
        client$crypto_ops$decrypt(crypto, page, client$env$mx)
    }, error = function(e) {
        message("chat.api: could not decrypt history: ", conditionMessage(e))
        list()
    })
    out <- list()
    for (d in dec) {
        if (!is.null(d$event_id)) {
            out[[as.character(d$event_id)]] <- d
        }
    }
    out
}

#' @export
chat_history.chat_matrix <- function(client, channel, limit = 50L,
                                     cursor = NULL, ..., require_complete = FALSE) {
    fn <- client$history_fn %||% mx.api::mx_messages
    sess <- mx.client::mx_client_session(client$env$mx)
    args <- list(sess, channel, dir = "b", limit = as.integer(limit))
    if (!is.null(cursor)) {
        # /messages `from` is a pagination token out of a previous
        # response, not an event id. Handing it an event id does not page
        # from that event -- which is exactly why the contract's cursor
        # is opaque and comes from here rather than off a message.
        args$from <- cursor
    }
    res <- do.call(fn, args)
    if (require_complete && !is.list(res$chunk)) {
        stop("chat_history(): missing Matrix history page", call. = FALSE)
    }
    chunk <- res$chunk %||% list()
    # Matrix pages backwards, so the chunk arrives newest-first. The
    # contract promises oldest-first, and this is the one place that
    # knows which direction it asked for.
    chunk <- rev(chunk)
    # The page in the shape a sync has, for the 2 readers chat_poll()
    # uses, so a picture or an encrypted message reads the same from
    # either: what a restart's backfill sees is what the poll would
    # have.
    self_id <- client$env$mx$user_id
    page <- stats::setNames(list(list(timeline = list(events = chunk))),
                            channel)
    page <- list(rooms = list(join = page))
    decrypted <- matrix_history_decrypt(client, page)
    media <- list()
    for (a in matrix_media_records(client, page, self_id)) {
        media[[as.character(a$event_id)]] <- a
    }
    contents <- matrix_event_contents(page)
    out <- list()
    creator <- NULL
    for (ev in chunk) {
        id <- as.character(ev$event_id %||% "")
        if (require_complete) {
            if (!is.character(ev$type) || length(ev$type) != 1L ||
                is.na(ev$type) || !nzchar(ev$type)) {
                stop("chat_history(): missing Matrix event type", call. = FALSE)
            }
            if (identical(ev$type, "m.room.create") && identical(ev$state_key, "")) {
                creator <- ev$sender
            }
            # A redaction removes the original text and, for an encrypted
            # event, its ciphertext. Both are absent from the visible history.
            if (!is.null(ev$unsigned$redacted_because)) next
            if (identical(ev$type, "m.room.encrypted") && is.null(decrypted[[id]])) {
                stop("chat_history(): could not decrypt Matrix event ", id, call. = FALSE)
            }
        }
        if (nzchar(id) && !is.null(decrypted[[id]])) {
            d <- decrypted[[id]]
            m <- matrix_decrypted_message(d, d$ts %||% ev$origin_server_ts,
                                          self_id)
            if (require_complete &&
                identical(d$type %||% "m.room.message", "m.room.message") &&
                (is.null(m) || is.na(m$body) ||
                 (is.na(matrix_kind_strict(d$msgtype)) && !length(m$attachments)))) {
                stop("chat_history(): unreadable Matrix message ", id, call. = FALSE)
            }
            if (!is.null(m)) {
                out[[length(out) + 1L]] <- m
            }
            next
        }
        if (!isTRUE(ev$type == "m.room.message")) {
            next
        }
        if (nzchar(id) && !is.null(media[[id]])) {
            a <- media[[id]]
            out[[length(out) + 1L]] <- matrix_media_message(a,
                a$ts %||% ev$origin_server_ts, contents)
            next
        }
        msgtype <- ev$content$msgtype %||% ""
        kind <- matrix_kind_strict(msgtype)
        if (require_complete && (is.na(kind) || !is.character(ev$content$body) ||
            length(ev$content$body) != 1L || is.na(ev$content$body))) {
            stop("chat_history(): unreadable Matrix message ", id, call. = FALSE)
        }
        if (is.na(kind)) {
            # A msgtype the contract has no word for, with nothing to
            # fetch: a location, a picture with no address. Skipping
            # beats inventing a kind: a consumer replaying history into
            # a transcript would otherwise get an empty "message" where
            # something else was.
            next
        }
        ms <- ev$origin_server_ts
        out[[length(out) + 1L]] <- chat_message(
            id = as.character(ev$event_id),
            channel = as.character(channel),
            sender = as.character(ev$sender %||% ""),
            body = as.character(ev$content$body %||% ""),
            ts = if (is.null(ms)) as.POSIXct(NA) else
            as.POSIXct(ms / 1000, origin = "1970-01-01"),
            thread = matrix_thread_root(ev$content[["m.relates_to"]]),
            markup = "plain", kind = kind,
            self = identical(ev$sender, client$env$mx$user_id),
            mentions = unlist(ev$content[["m.mentions"]]$user_ids,
                              use.names = FALSE),
            raw = ev)
    }
    # `end` continues further back. The spec omits it when there is
    # nothing older, which is how a consumer paging to the start of a
    # room knows to stop -- an empty chunk is not the signal, because a
    # window can be all state events and still have history behind it.
    page <- list(messages = out, cursor = res$end)
    if (require_complete) {
        page <- c(page, list(complete = TRUE, creator = creator))
    }
    page
}

#' @export
chat_pending.chat_matrix <- function(client, ...) {
    if (!matrix_invites_available()) {
        stop("chat_pending() needs an mx.client with ",
             "mx_extract_invite_records(). Upgrade mx.client.", call. = FALSE)
    }
    fn <- client$pending_fn %||% mx.api::mx_sync
    # No `since`. That is the whole point: a homeserver that only
    # reports invites newer than the cursor will never mention, in the
    # poll loop, an invitation issued while this client was down.
    # timeout 0 makes it a snapshot rather than a long poll.
    sess <- mx.client::mx_client_session(client$env$mx)
    sync <- fn(sess, timeout = 0L)
    recs <- mx.client::mx_extract_invite_records(sync, client$env$mx$user_id)
    list(invites = lapply(recs, function(r) {
        chat_invite(channel = as.character(r$room_id),
                    inviter = r$inviter %||% NA_character_, raw = r)
    }))
}

#' @export
chat_mark_read.chat_matrix <- function(client, channel, message_id, ...) {
    ok <- tryCatch({
        fn <- client$read_fn %||% mx.api::mx_read_receipt
        sess <- mx.client::mx_client_session(client$env$mx)
        fn(sess, channel, message_id)
        TRUE
    }, error = function(e) FALSE)
    invisible(ok)
}

#' @export
chat_edit.chat_matrix <- function(client, channel, message_id, text,
                                  markup = c("plain", "markdown"),
                                  rich = NULL, kind = "message",
                                  content = NULL, ...) {
    markup <- match.arg(markup)
    content <- chat_content_keys(content)
    msgtype <- matrix_msgtype(kind)
    html <- if (identical(markup, "markdown")) {
        mx.client::mx_markdown_to_html(text)
    } else {
        NULL
    }
    # A supplied fragment wins over one rendered from markdown: the
    # caller has markup the renderer cannot express, which is the only
    # reason to pass one.
    if (!is.null(rich)) {
        html <- rich
    }
    new_content <- list(msgtype = msgtype, body = text)
    if (!is.null(html)) {
        new_content$format <- "org.matrix.custom.html"
        new_content$formatted_body <- html
    }
    # A caller's keys go in the replacement, which is what a client that
    # understands edits shows, and in the fallback copy around it, as the
    # formatted text does: a client showing the edit event itself, its
    # original out of view, still has them. Encrypted, they ride inside
    # the ciphertext with the rest.
    new_content <- c(new_content, content)
    extra <- list(`m.new_content` = new_content,
                  `m.relates_to` = list(rel_type = "m.replace", event_id = message_id))
    if (!is.null(html)) {
        extra$format <- "org.matrix.custom.html"
        # The "* " prefix is the convention for the fallback copy: a
        # client too old to understand m.replace renders this event as
        # an ordinary message, and the asterisk is what tells a reader
        # it is a correction rather than the bot repeating itself.
        extra$formatted_body <- paste0("* ", html)
    }
    extra <- c(extra, content)
    # In an encrypted room the whole event -- the "* " fallback body, the
    # m.new_content and the relation -- is encrypted with Megolm, so the
    # replacement text never reaches the homeserver in the clear. The
    # crypto send path carries the relation as extra content.
    crypto <- matrix_crypto_require(client)
    if (!is.null(crypto) &&
        client$crypto_ops$encrypted(crypto, client$env$mx, channel)) {
        # markdown = FALSE: the fallback's formatted_body is already in
        # `extra` ("* " + html), so letting the content builder render
        # "* text" again would turn the asterisk into a bullet list.
        event <- client$crypto_ops$send(crypto, client$env$mx, channel,
            paste0("* ", text), msgtype = msgtype, markdown = FALSE,
            extra = extra)
        return(invisible(as.character(event)))
    }
    sess <- mx.client::mx_client_session(client$env$mx)
    fn <- client$edit_fn %||% mx.api::mx_send
    invisible(as.character(fn(sess, channel, paste0("* ", text),
                              msgtype = msgtype, extra = extra)))
}

# A send carrying a caller-supplied HTML fragment. mx_send_text() builds
# formatted_body itself out of markdown and takes no argument for one
# already rendered, so this goes through mx_send(), which takes the
# content wholesale.
#
# text is still the body. Matrix's own model is a plain body plus an
# optional formatted one, and a client that cannot render the markup --
# or a push notification, which never does -- shows the body.
matrix_send_rich <- function(client, channel, text, rich, msgtype,
                             thread = NULL) {
    sess <- mx.client::mx_client_session(client$env$mx)
    fn <- client$rich_fn %||% mx.api::mx_send
    extra <- list(format = "org.matrix.custom.html", formatted_body = rich)
    if (!is.null(thread)) {
        extra[["m.relates_to"]] <- matrix_thread_relation(thread)
    }
    fn(sess, channel, text, msgtype = msgtype, extra = extra)
}

# A threaded reply's relation, for the sends that bypass mx_send_text():
# it renders its own HTML and has nowhere to put a supplied fragment or
# a caller's keys. The relation is the one it builds, fallback included,
# so such a reply is threaded in exactly the clients a plain one is.
matrix_thread_relation <- function(thread) {
    list(rel_type = "m.thread", event_id = thread, is_falling_back = TRUE,
         "m.in_reply_to" = list(event_id = thread))
}

# A send carrying a caller's own content keys (chat_send(content =)) in
# a room that is not encrypted. mx_send_text() takes no extra content,
# so this builds the event it would have built -- HTML rendered from
# markdown with the mentions as pills, m.mentions, the thread relation
# -- or carries the caller's fragment as matrix_send_rich() does, and
# adds the keys last. m.mentions goes in with a fragment too, since the
# notification depends on it; only the pills need HTML of chat.api's
# own. Through the rich seam: both are an mx_send() with extra content.
matrix_send_content <- function(client, channel, text, msgtype, content,
                                rich = NULL, markdown = FALSE,
                                mentions = NULL, thread = NULL) {
    html <- rich
    if (is.null(html) && (isTRUE(markdown) || length(mentions))) {
        html <- mx.client::mx_markdown_to_html(text)
        if (length(mentions)) {
            html <- mx.client::mx_pill_mentions(html, mentions)
        }
    }
    extra <- list()
    if (!is.null(html)) {
        extra$format <- "org.matrix.custom.html"
        extra$formatted_body <- html
    }
    if (length(mentions)) {
        extra[["m.mentions"]] <- list(user_ids = as.list(mentions))
    }
    if (!is.null(thread)) {
        extra[["m.relates_to"]] <- matrix_thread_relation(thread)
    }
    sess <- mx.client::mx_client_session(client$env$mx)
    fn <- client$rich_fn %||% mx.api::mx_send
    fn(sess, channel, text, msgtype = msgtype, extra = c(extra, content))
}

# The contract's kind vocabulary as a Matrix msgtype, plus a documented
# way past it: a kind already spelled as a msgtype goes out as itself.
# The contract has no word for an image or a file, and mapping those to
# m.text -- which is what an unrecognized kind falls to -- posts a text
# message whose body is a filename. Better a caller that names a Matrix
# type explicitly than one forced around the contract to send it.
#
# Shared by chat_send() and chat_edit(): an edit carries the msgtype in
# its m.new_content, so an edit that assumed m.text would quietly turn
# an m.notice into an ordinary message the first time it fired -- and
# m.notice is what stops a bot's own output triggering other bots.
matrix_msgtype <- function(kind) {
    if (identical(kind, "notice")) {
        "m.notice"
    } else if (identical(kind, "emote")) {
        "m.emote"
    } else if (is.character(kind) && length(kind) == 1L &&
        startsWith(kind, "m.")) {
        kind
    } else {
        "m.text"
    }
}
