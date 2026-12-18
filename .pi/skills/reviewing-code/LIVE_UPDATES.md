# Live Updates: SSE, Postgres LISTEN/NOTIFY

Walk through the life of one open page: connect, first load, change, dropped
connection, deploy, lost access. Each step has its own bug.

- **Who gets the signal.** Its content may be only "something changed", but its
  recipients still follow the permission rule. A signal to a whole account about a
  private record says when its owner is working. When a record changes hands, the people
  who lose it need a signal too.
- **First load.** Subscribe, then fetch. The other way round loses a change made in
  between.
- **Every reconnect fetches again**, for the browser's stream and for the server's
  LISTEN connection. Postgres keeps nothing for a listener that was away.
- **NOTIFY is sent at commit**, and identical ones in a transaction are merged. A write
  path without the trigger is silent: look for tables and manual scripts that the
  triggers don't cover.
- **LISTEN needs its own session**, on the writer and not through a transaction-mode
  pooler.
- **A dead connection is silent.** Something must notice: a probe that the process sends
  to itself, and a time limit in the browser for a stream that says nothing.
- **Heartbeats** come more often than the shortest idle timeout on the way (load
  balancer, proxy, platform), and the content type is one the proxy doesn't buffer.
- **A long stream outlives its session.** Check it again while the stream is open, so an
  expired session or a deactivated person is cut off.
- **Deploys cut every stream at once.** Reconnect after a random delay. For the server's
  side, see *Stopping* in [MIGRATIONS_AND_DEPLOYS.md](MIGRATIONS_AND_DEPLOYS.md).
- **Bursts.** Many changes in a second should lead to one refetch.
