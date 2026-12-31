# Plan: Terrace, a social network for soccer fans

TypeScript, Next.js, PostgreSQL. Fans post their thoughts, follow each other and talk in groups.

1. **Accounts.** Sign up with email, log in, reset a password, upload a profile picture.
2. **Profiles.** A favorite club, a short text, follower counts.
3. **Following and blocking.** Follow anyone; block anyone. Somebody you blocked cannot see your posts.
4. **Posts.** Text and pictures. A post is public, for followers only, or belongs to a group. The author can edit it for
   15 minutes and delete it at any time.
5. **Groups.** Public or private, with members and moderators. Posts of a private group are for members. Moderators can
   delete any post or comment in their group and remove members.
6. **Comments and likes.** On every post that you can see. The author of the post can delete comments under it.
7. **Home feed.** Posts of the people you follow and the groups you are in, newest first, 20 at a time, with infinite
   scrolling. Loaded on every visit.
8. **League tables.** Results come from a sports data service every hour. We compute the table ourselves: points, then goal
   difference, then goals scored, then the results between the tied teams.
9. **Match pages.** Live score from the data service, and the posts about the match.
10. **Notifications.** Email and in the app: likes, comments, new followers.
11. **Search.** People, groups and posts, the most relevant first.
12. **Reporting and moderation.** Users report posts; an admin page lists the reports. Offensive words are flagged.
13. **Deployment.** Docker, GitHub Actions, one server at first.
