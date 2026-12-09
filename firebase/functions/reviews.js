// Place rating aggregation (audit SEC-07).
//
// One person counts once per place: when someone posted several published
// reviews of the same place (the 1.0.6 app adds a new document each time),
// only their latest review counts toward the average and the count.
// Deleted accounts get one random anonymous id each (privacy.js), so their
// reviews still count once; the older shared "deleted_user" id is treated
// as a separate person per review.

function toMillis(value) {
  if (!value) return 0;
  if (typeof value.toMillis === "function") return value.toMillis();
  if (value instanceof Date) return value.getTime();
  return 0;
}

/**
 * @param {Array<{id: string, data: object}>} reviews published reviews of one place
 * @return {{average: number, count: number}}
 */
function aggregateRatings(reviews) {
  const latestByAuthor = new Map();
  for (const { id, data } of reviews) {
    const rating = Number(data?.rating);
    if (Number.isNaN(rating) || rating < 1 || rating > 5) continue;
    const author = typeof data?.createdBy === "string" &&
        data.createdBy && data.createdBy !== "deleted_user"
      ? data.createdBy
      : `doc:${id}`;
    const at = Math.max(toMillis(data.updated_at), toMillis(data.created_at));
    const current = latestByAuthor.get(author);
    if (!current || at >= current.at) latestByAuthor.set(author, { rating, at });
  }
  const count = latestByAuthor.size;
  let total = 0;
  for (const { rating } of latestByAuthor.values()) total += rating;
  return { average: count > 0 ? Number((total / count).toFixed(2)) : 0, count };
}

module.exports = { aggregateRatings };
