# One complete /rooms/{roomId}/state response supplies both the metadata
# and audience. Separate membership and join-rule requests can disagree.
matrix_audience_info <- function(state, room) {
    invalid <- function() stop("Incomplete or malformed Matrix room state.", call. = FALSE)
    string <- function(x) is.character(x) && length(x) == 1L && !is.na(x)
    object <- function(x) {
        is.list(x) && !is.data.frame(x) && (!length(x) ||
            (!is.null(names(x)) && !anyNA(names(x)) && all(nzchar(names(x))) &&
             !anyDuplicated(names(x))))
    }
    if (!is.list(state) || !length(state) || !is.null(names(state))) invalid()
    valid_event <- function(ev) {
        object(ev) && string(ev[["type"]]) &&
            nzchar(ev[["type"]]) && string(ev[["state_key"]]) &&
            object(ev[["content"]]) &&
            (!("unsigned" %in% names(ev)) || object(ev[["unsigned"]])) &&
            (!("room_id" %in% names(ev)) || identical(ev[["room_id"]], room))
    }
    if (!all(vapply(state, valid_event, logical(1)))) invalid()
    types <- vapply(state, "[[", character(1), "type")
    keys <- vapply(state, "[[", character(1), "state_key")
    if (anyDuplicated(data.frame(types, keys))) invalid()
    field <- function(type, name, required = TRUE) {
        i <- which(types == type & keys == "")
        if (length(i)) {
            value <- state[[i]][["content"]][[name]]
            if (string(value) && nzchar(value)) return(value)
        }
        if (required) invalid()
        NULL
    }
    create <- which(types == "m.room.create" & keys == "")
    if (length(create) != 1L) invalid()
    # Redaction may remove the room type in older room versions.
    if ("redacted_because" %in% names(state[[create]][["unsigned"]])) invalid()
    creation <- state[[create]][["content"]]
    room_type <- if ("type" %in% names(creation)) field("m.room.create", "type") else ""
    members <- types == "m.room.member"
    ids <- keys[members]
    if (!length(ids) || any(!grepl("^@[^:[:space:]]+:[^[:space:]]+$", ids))) invalid()
    membership <- vapply(state[members], function(ev) {
        value <- ev[["content"]][["membership"]]
        if (!string(value) || !value %in% c("join", "invite", "knock", "leave", "ban")) {
            invalid()
        }
        value
    }, character(1))
    names(membership) <- ids
    # A third-party invite can authorize a future join before the server
    # knows the invitee's Matrix ID. Redacted invites have empty content.
    third_party <- types == "m.room.third_party_invite"
    active <- vapply(state[third_party], function(ev) length(ev[["content"]]) > 0L, logical(1))
    audience <- list(room_type = room_type,
                     join_rule = field("m.room.join_rules", "join_rule"),
                     history_visibility = field("m.room.history_visibility", "history_visibility"),
                     membership = membership, third_party_invites = keys[third_party][active])
    list(id = room, name = field("m.room.name", "name", FALSE),
         topic = field("m.room.topic", "topic", FALSE), audience = audience)
}
