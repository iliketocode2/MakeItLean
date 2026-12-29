// feedd <data file> <port>: GET /feed?user=U&before=T over HTTP/1.1, on 127.0.0.1.
// This file moves bytes. What a feed holds is computed in the other files, each compared with the spec by `mil native`.
#include <arpa/inet.h>
#include <netinet/tcp.h>
#include <sys/epoll.h>
#include <sys/socket.h>
#include <unistd.h>

#include <cerrno>
#include <charconv>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <string>
#include <string_view>
#include <unordered_map>

#include "feed.hh"
#include "follows.hh"
#include "mil_native.h"

static Tables tables;
static Follows follows;

// The numbers of posts and of follow rows, then the four columns; nothing may be missing or left over.
static bool load(const char *path) {
    std::ifstream f(path, std::ios::binary | std::ios::ate);
    if (!f) return false;
    uint64_t size = uint64_t(f.tellg());
    uint32_t n[2];
    f.seekg(0);
    if (size < sizeof n || !f.read(reinterpret_cast<char *>(n), sizeof n)) return false;
    if (size != sizeof n + 8 * (uint64_t(n[0]) + n[1])) return false;
    auto column = [&](std::vector<uint32_t> &v, uint32_t rows) {
        v.resize(rows);
        return bool(f.read(reinterpret_cast<char *>(v.data()), std::streamsize(rows) * 4));
    };
    if (!column(tables.authors, n[0]) || !column(tables.times, n[0]) || !column(follows.froms, n[1]) || !column(follows.tos, n[1])) return false;
    tables.make_index();
    follows.make_index();
    return true;
}

// Takes `text` from the front of `s`.
static bool take(std::string_view &s, std::string_view text) {
    if (!s.starts_with(text)) return false;
    s.remove_prefix(text.size());
    return true;
}

// Takes a whole number below 2^32 from the front of `s`.
static bool take(std::string_view &s, uint32_t &out) {
    auto [end, error] = std::from_chars(s.data(), s.data() + s.size(), out);
    if (error != std::errc()) return false;
    s.remove_prefix(size_t(end - s.data()));
    return true;
}

static void bad_request(std::string &out) { out += "HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"; }

// Appends the response to one request. False if the request is not valid.
static bool respond(std::string_view r, std::string &out) {
    uint32_t user, before;
    if (!take(r, "GET /feed?user=") || !take(r, user) || !take(r, "&before=") || !take(r, before) || !take(r, " HTTP/1.1\r\n")) {
        bad_request(out);
        return false;
    }
    uint32_t ids[kPageSize];
    auto whom = follows.of(user);
    size_t n = feed(tables, whom.data(), whom.size(), before, ids);
    uint8_t body[11 * kPageSize + 2];
    size_t size = render(ids, n, body, sizeof body);
    out += "HTTP/1.1 200 OK\r\nContent-Length: " + std::to_string(size) + "\r\n\r\n" + std::string(reinterpret_cast<char *>(body), size);
    return true;
}

struct Connection {
    std::string in, out;    // not a whole request yet; not sent yet
    bool closing = false;   // a request was not valid: nothing after it is read as a request
    bool finished = false;  // everything was sent, and the other side was told so
};

static int ep, listener;

static void watch(int fd, uint32_t what, int op = EPOLL_CTL_MOD) {
    epoll_event e{};
    e.events = what;
    e.data.fd = fd;
    epoll_ctl(ep, op, fd, &e);
}

// Sends what it can. A client that does not read makes only itself wait. False if the connection is broken.
static bool flush(int fd, Connection &c) {
    size_t sent = 0;
    while (sent < c.out.size()) {
        ssize_t k = send(fd, c.out.data() + sent, c.out.size() - sent, MSG_NOSIGNAL);
        if (k < 0 && errno == EINTR) continue;
        if (k < 0 && errno != EAGAIN) return false;
        if (k < 0) break;
        sent += size_t(k);
    }
    c.out.erase(0, sent);
    return true;
}

// Answers the whole requests in what was read.
static bool answer(int fd, Connection &c) {
    // All responses go out together, in the one `flush` at the end.
    size_t at = 0;
    for (size_t end; !c.closing && (end = c.in.find("\r\n\r\n", at)) != std::string::npos; at = end + 4)
        c.closing = !respond(std::string_view(c.in).substr(at, end + 4 - at), c.out);
    c.in.erase(0, at);
    if (!c.closing && c.in.size() > 65536) {  // a request without an end
        bad_request(c.out);
        c.closing = true;
    }
    return flush(fd, c);
}

// Reads and answers once. False when the connection is over.
static bool serve(int fd, Connection &c, uint32_t ready) {
    static char buffer[1 << 16];
    bool waited = !c.out.empty();
    if (waited && !flush(fd, c)) return false;
    if (!waited && (ready & (EPOLLIN | EPOLLHUP | EPOLLERR))) {
        ssize_t k = recv(fd, buffer, sizeof buffer, 0);
        if (k < 0 && (errno == EAGAIN || errno == EINTR)) return true;
        if (k <= 0) return false;
        if (!c.closing) {
            c.in.append(buffer, size_t(k));
            if (!answer(fd, c)) return false;
        }
    }
    if (c.out.empty() && c.closing && !c.finished) {
        shutdown(fd, SHUT_WR);
        c.finished = true;
    }
    if (waited != !c.out.empty()) watch(fd, c.out.empty() ? EPOLLIN : EPOLLOUT);  // no more reading until it is sent
    return true;
}

int main(int argc, char **argv) {
    uint32_t port = 0;
    std::string_view p = argc == 3 ? argv[2] : "";
    if (!take(p, port) || !p.empty() || port == 0 || port > 65535) return std::fputs("usage: feedd <data file> <port>\n", stderr), 2;
    if (!load(argv[1])) return std::fprintf(stderr, "feedd: %s is not a data file\n", argv[1]), 2;
    int one = 1;
    listener = socket(AF_INET, SOCK_STREAM | SOCK_NONBLOCK, 0);
    setsockopt(listener, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one);
    sockaddr_in addr{};
    addr.sin_family = AF_INET;
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    addr.sin_port = htons(uint16_t(port));
    if (bind(listener, reinterpret_cast<sockaddr *>(&addr), sizeof addr) != 0 || listen(listener, 128) != 0) return std::perror("feedd"), 1;
    ep = epoll_create1(0);
    watch(listener, EPOLLIN, EPOLL_CTL_ADD);
    std::puts("ready");
    std::fflush(stdout);
    std::unordered_map<int, Connection> connections;
    epoll_event events[64];
    for (;;) {
        int n = epoll_wait(ep, events, 64, -1);
        for (int i = 0; i < n; i++) {
            int fd = events[i].data.fd;
            if (fd == listener) {
                int c = accept4(listener, nullptr, nullptr, SOCK_NONBLOCK);
                if (c >= 0) {
                    setsockopt(c, IPPROTO_TCP, TCP_NODELAY, &one, sizeof one);
                    connections.try_emplace(c);
                    watch(c, EPOLLIN, EPOLL_CTL_ADD);
                } else if (errno == EMFILE || errno == ENFILE) watch(listener, 0);  // full: until a connection ends
            } else if (!serve(fd, connections[fd], events[i].events)) {
                connections.erase(fd);
                close(fd);
                watch(listener, EPOLLIN);
            }
        }
    }
}
