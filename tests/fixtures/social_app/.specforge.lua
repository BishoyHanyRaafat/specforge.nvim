return {
  language = "go",
  framework = "gin",
  generator = "swaggo",
  defaults = {
    accept = "json",
    produce = "json",
    errors = {
      { code = 400, type = "common.ErrorResponse" },
      { code = 500, type = "common.ErrorResponse" },
    },
    response_helpers = {
      ["common.BadRequest"] = { code = 400, type = "common.ErrorResponse" },
    },
  },
  tags = {
    Posts = "Post management",
    Users = "User management",
  },
}
