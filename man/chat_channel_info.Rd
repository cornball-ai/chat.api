% tinyrox says don't edit this manually, but it can't stop you!
\name{chat_channel_info}
\alias{chat_channel_info}
\title{Describe a channel}
\usage{
chat_channel_info(client, channel, ...)
}
\arguments{
\item{client}{A \code{chat_client}.}

\item{channel}{Channel/room identifier.}

\item{...}{Adapter-specific options.}
}
\value{
A list with \code{id}, \code{name}, and \code{topic}.
  \code{id} is the channel as the platform addresses it; \code{name}
  and \code{topic} are character or NULL.
}
\description{
Returns the channel's descriptive metadata: what it is called and what
it is for.
}
\details{
By default membership is fetched separately by \code{\link{chat_members}}.
On Matrix, pass \code{audience = TRUE} to fetch one full room-state
snapshot. The additional \code{audience} field holds \code{room_type}
(an empty string for an ordinary room), \code{join_rule},
\code{history_visibility}, \code{membership} (a character vector of
membership states named by user ID), and \code{third_party_invites}
(active state keys). Missing creation, membership, join-rule or history
state, or a malformed response, raises an error. Other adapters may
omit \code{audience}.

A NULL field means the channel has no such thing: a Matrix room with
no \code{m.room.name} really has no name. An adapter that cannot
answer at all throws, so "cannot ask" and "asked, and there is none"
stay distinguishable. Check \code{chat_capabilities()$channel_info}
first.

}
\examples{
\dontrun{
# Requires a saved Matrix configuration and a joined room.
cl <- chat_matrix(app = "mybot")
chat_channel_info(cl, "#general:example.org")
}
}
