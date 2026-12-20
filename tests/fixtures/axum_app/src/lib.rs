use axum::{routing::{get, post}, Json, Router};

pub struct NewUser {
    pub name: String,
}

pub struct User {
    pub id: i64,
    pub name: String,
}

async fn list_users() -> Json<Vec<User>> {
    Json(vec![])
}

async fn create_user(Json(payload): Json<NewUser>) -> Json<User> {
    Json(User { id: 1, name: payload.name })
}

async fn health() -> &'static str {
    "ok"
}

pub fn router() -> Router {
    Router::new()
        .route("/users", get(list_users).post(create_user))
        .nest("/api", Router::new().route("/health", get(health)))
}
