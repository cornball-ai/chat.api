if (!requireNamespace("mx.client", quietly = TRUE)) exit_file("needs mx.client")

local({
    room <- "!room:example.org"
    event <- function(type, content, key = "") {
        list(type = type, state_key = key, content = content, room_id = room)
    }
    member <- function(id, state) event("m.room.member", list(membership = state), id)
    all_state <- list(
        event("m.room.create", list(room_version = "11")),
        event("m.room.join_rules", list(join_rule = "invite")),
        event("m.room.history_visibility", list(history_visibility = "shared")),
        member("@bot:example.org", "join"), member("@owner:example.org", "join"),
        event("m.room.name", list(name = "Private chat")),
        event("m.room.topic", list(topic = "Test topic")))
    calls <- 0L
    state <- all_state
    read_state <- function(session, id) {
        stopifnot(identical(id, room))
        calls <<- calls + 1L
        state
    }
    client <- chat_matrix(mx = list(server = "https://example.invalid", token = "x",
                                    user_id = "@bot:example.org", device_id = "DEV"),
                          .sync = function(...) NULL, .extract = function(...) list(),
                          .send = function(...) NULL, .media = function(...) NULL,
                          .info = list(name = function(...) "regular metadata",
                                       topic = function(...) NULL, state = read_state))
    expect_identical(chat_channel_info(client, room)$name, "regular metadata")
    expect_identical(calls, 0L)
    get_info <- function() chat_channel_info(client, room, audience = TRUE)
    info <- get_info()
    expect_identical(calls, 1L)
    expect_identical(info$id, room)
    expect_identical(info$name, "Private chat")
    expect_identical(info$topic, "Test topic")
    expect_identical(info$audience, list(room_type = "", join_rule = "invite",
        history_visibility = "shared",
        membership = c("@bot:example.org" = "join", "@owner:example.org" = "join"),
        third_party_invites = character()))

    state <- c(all_state, list(member("@guest:example.org", "knock"),
                               member("@invitee:example.org", "invite"),
                               event("m.room.third_party_invite", list(display_name = "guest"), "a"),
                               event("m.room.third_party_invite", list(), "withdrawn")))
    expect_identical(get_info()$audience$third_party_invites, "a")
    expect_identical(unname(tail(get_info()$audience$membership, 2)), c("knock", "invite"))
    state[[1]]$content$type <- "m.space"
    expect_identical(get_info()$audience$room_type, "m.space")

    for (i in list(1L, 2L, 3L, 4:5)) {
        state <- all_state[-i]
        expect_error(get_info(), "Matrix room state")
    }
    for (bad in list(list(), c(all_state, all_state[4]),
                     list(events = all_state), c(all_state, list(NA)))) {
        state <- bad
        expect_error(get_info(), "Matrix room state")
    }
    for (bad in list(list(), list(membership = c("join", "leave")),
                     list(membership = "unrecognized"), list(membership_alias = "join"))) {
        state <- all_state
        state[[4]]$content <- bad
        expect_error(get_info(), "Matrix room state")
    }
    state <- all_state
    state[[1]]$content <- list("malformed creation")
    expect_error(get_info(), "Matrix room state")
    state <- all_state
    state[[1]]$unsigned <- list(redacted_because = list())
    expect_error(get_info(), "Matrix room state")
    state <- all_state
    state[[4]]$room_id <- "!other:example.org"
    expect_error(get_info(), "Matrix room state")
    state <- all_state
    state[[4]]$state_key <- "@bot"
    expect_error(get_info(), "Matrix room state")
    client$info_fn$state <- function(...) stop("state read failed")
    expect_error(get_info(), "state read failed")
})
